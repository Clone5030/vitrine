#!/usr/bin/env python3
"""Compile the actual dropdown close geometry/curves with portable CGRect shims.
Runs without UIKit or a simulator.
"""
from pathlib import Path
import os
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'tweak/Sources/Redesigned/ContextMenu/SGRDropdownController.m'
source = SOURCE.read_text()


def function(name):
    start = re.search(r'^static [^\n]*\b' + name + r'\(', source, re.M).start()
    body = source.index('{', start)
    depth = 1
    end = body + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]


names = ('morphMix', 'morphClamp', 'morphSmooth', 'morphGeometry',
         'morphRelease', 'morphLensRadius', 'dropdownLandingEase',
         'dropdownLandingLift', 'morphFlightFrame', 'dropdownRootReverseFrame',
         'dropdownRootReverseLens', 'dropdownUsesHostedClose',
         'dropdownHostedCloseOpacity', 'dropdownHostedCloseBlur',
         'dropdownAnchorFaceOpacity', 'morphRect', 'dropdownSubmenuReturnProgress',
         'dropdownCollapseFrame', 'dropdownStackClosingTransform', 'dropdownStackClosingOpacity')
shim = r'''
#include <assert.h>
#include <math.h>
#include <stdio.h>
typedef double CGFloat;
typedef long NSInteger;
typedef int BOOL;
typedef struct {double x,y;} CGPoint;
typedef struct {double width,height;} CGSize;
typedef struct {CGPoint origin;CGSize size;} CGRect;
typedef struct {double a,b,c,d,tx,ty;} CGAffineTransform;
static CGAffineTransform CGAffineTransformMake(double a,double b,double c,double d,double tx,double ty){return (CGAffineTransform){a,b,c,d,tx,ty};}
#define MAX(a,b) ((a)>(b)?(a):(b))
#define MIN(a,b) ((a)<(b)?(a):(b))
static CGRect CGRectMake(double x,double y,double w,double h){return (CGRect){{x,y},{w,h}};}
#define CGRectGetMidX(r) ((r).origin.x+(r).size.width/2)
#define CGRectGetMidY(r) ((r).origin.y+(r).size.height/2)
#define CGRectGetMinY(r) ((r).origin.y)
static const CGFloat kRadius=30,kPlayerLaunchEnd=.42,kPlayerReleaseStart=.36;
'''
checks = r'''
static void eq(CGRect a,CGRect b) {
    assert(fabs(a.origin.x-b.origin.x)<1e-8 && fabs(a.origin.y-b.origin.y)<1e-8);
    assert(fabs(a.size.width-b.size.width)<1e-8 && fabs(a.size.height-b.size.height)<1e-8);
}
int main(void) {
    int poses=0;
    for(int bits=0;bits<32;bits++) {
        BOOL p=bits&1,s=bits&2,h=bits&4,a=bits&8,r=bits&16;
        assert(dropdownUsesHostedClose(p,s,h,a,r)==(bits==20));
    }
    assert(dropdownHostedCloseOpacity(0)==1 && dropdownHostedCloseOpacity(1)==0);
    assert(dropdownHostedCloseBlur(0)==0 && dropdownHostedCloseBlur(1)==9);
    double previous=1; long previousBlur=0;
    for(int i=0;i<=1000;i++) {
        double t=i/1000.,alpha=dropdownHostedCloseOpacity(t);
        long blur=dropdownHostedCloseBlur(t);
        assert(alpha>=0 && alpha<=previous+1e-9 && blur>=previousBlur && blur<=9);
        if(t>=.50) assert(alpha<1e-9);
        if(t<=.90) assert(dropdownAnchorFaceOpacity(1-t)==0);
        previous=alpha; previousBlur=blur;
    }
    for(int w=200;w<=360;w+=20) for(int h=180;h<=520;h+=20)
    for(int anchorY=40;anchorY<=800;anchorY+=760) for(int initial=0;initial<=2;initial++) {
        CGRect anchor=CGRectMake(330,anchorY,44,44), settled=CGRectMake(18,180,w,h);
        CGRect current=CGRectMake(18+initial*4,180-initial*6,w-initial*8,h-initial*10);
        double initialLens=initial*.22;
        eq(dropdownRootReverseFrame(anchor,settled,current,1,0),current);
        eq(dropdownRootReverseFrame(anchor,settled,current,1,1),anchor);
        assert(fabs(dropdownRootReverseLens(initialLens,1,0)-initialLens)<1e-8);
        assert(dropdownRootReverseLens(initialLens,1,1)==1);
        for(int i=0;i<=1000;i++) {
            double t=i/1000.;
            CGRect f=dropdownRootReverseFrame(anchor,settled,current,1,t);
            double l=dropdownRootReverseLens(initialLens,1,t);
            double r=morphLensRadius(f.size,l);
            assert(isfinite(f.origin.x)&&isfinite(f.origin.y)&&isfinite(f.size.width)&&isfinite(f.size.height));
            assert(f.size.width>0 && f.size.height>0 && l>=0 && l<=1);
            assert(r>=0 && 2*r<=MIN(f.size.width,f.size.height)+1e-9);
            poses++;
        }
    }
    int stackPoses=0;
    CGRect target=CGRectMake(330,40,44,44);
    for(int h=100;h<=680;h+=20) for(int depth=1;depth<=7;depth++) {
        CGSize size={250,h}; CGPoint center={260,80+h/2.};
        CGFloat scale=1-.045*(depth/7.);
        CGRect start=CGRectMake(center.x-size.width*scale/2+5,center.y-size.height*scale/2-5,size.width*scale,size.height*scale);
        eq(dropdownCollapseFrame(start,target,0,0),start);
        eq(dropdownCollapseFrame(start,target,1,0),target);
        double lastW=start.size.width,lastH=start.size.height,lastAlpha=1;
        for(int i=0;i<=1000;i++) {
            double t=i/1000.;
            CGRect pose=dropdownCollapseFrame(start,target,t,0);
            CGAffineTransform tr=dropdownStackClosingTransform(pose,size,center);
            CGRect mapped=CGRectMake(center.x+tr.tx-size.width*tr.a/2,
                center.y+tr.ty-size.height*tr.d/2,size.width*tr.a,size.height*tr.d);
            eq(mapped,pose);
            double a=dropdownStackClosingOpacity(t);
            assert(isfinite(tr.a)&&isfinite(tr.d)&&isfinite(tr.tx)&&isfinite(tr.ty));
            assert(tr.a>0&&tr.d>0&&tr.b==0&&tr.c==0);
            assert(pose.size.width<=lastW+1e-8&&pose.size.height<=lastH+1e-8);
            assert(a>=0&&a<=lastAlpha+1e-8);
            lastW=pose.size.width;lastH=pose.size.height;lastAlpha=a;
            stackPoses++;
        }
        assert(lastAlpha<1e-9);
    }
    printf("OK: 32 routing combinations, 1001 blur/fade samples, %d reverse poses, %d synchronized stack poses\n",poses,stackPoses);
}
'''
with tempfile.TemporaryDirectory() as tmp:
    code = Path(tmp) / 'proof.c'
    executable = Path(tmp) / 'proof'
    code.write_text(shim+'\n'+'\n'.join(function(n) for n in names)+'\n'+checks)
    subprocess.run([os.environ.get('CC','cc'), '-std=c99','-Wall','-Wextra','-Werror',str(code),'-lm','-o',str(executable)],check=True)
    subprocess.run([str(executable)],check=True)
