#import "SGPortRenderer.h"
#import "Core/SGCore.h"
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>

static id<MTLFunction> stage(id<MTLLibrary> library, MTLFunctionType type, NSString *suffix) {
    NSString *exact = type == MTLFunctionTypeVertex ? @"chromaVertex" : @"chromaFragment";
    if ([library.functionNames containsObject:exact]) return [library newFunctionWithName:exact];
    for (NSString *prefix in @[@"glass_", @"chroma_", @"port_"]) {
        NSString *name = [prefix stringByAppendingString:suffix];
        if (![library.functionNames containsObject:name]) continue;
        id<MTLFunction> fn = [library newFunctionWithName:name];
        if (fn.functionType == type) return fn;
    }
    for (NSString *name in library.functionNames) {
        id<MTLFunction> fn = [library newFunctionWithName:name];
        if (fn.functionType == type) return fn;
    }
    return nil;
}

// Compiled with the package so the map and its line vertex use precisely the
// same view-to-local transform. This pass never samples its own render target.
static NSString *const auxiliary =
    @"\nstruct SGMapInput { metal::float2 local [[user(loc0)]]; };\n"
    "fragment metal::float4 sgMap(SGMapInput in [[stage_in]],constant ChromaLine &line [[buffer(1)]],"
    "metal::texture2d<float> ink [[texture(0)]],metal::texture2d<uint> ids [[texture(1)]],"
    "metal::texture2d<float> info [[texture(2)]]) {\n"
    "constexpr metal::sampler s(metal::filter::linear,metal::address::clamp_to_edge);\n"
    "auto uv=(in.local-line.texRect.xy)/line.texRect.zw; auto g=ink.sample(s,uv);\n"
    "auto size=metal::uint2(ids.get_width(),ids.get_height());"
    "auto p=metal::min(metal::uint2(metal::saturate(uv)*metal::float2(size)),size-1u);"
    "uint i=ids.read(p).x; auto w=info.read(metal::uint2(i,0));"
    "float x=metal::saturate((in.local.x-w.x)/metal::max(w.y-w.x,.001f));"
    "if(uint(info.read(metal::uint2(i,1)).z)&4u) x=1-x;"
    "float sung=(i!=255u && line.now>=metal::mix(w.z,w.w,x))?g.z:0;"
    "return metal::saturate(metal::float4(g.x,g.z,sung,g.z*line.singing)*metal::saturate(line.opacity))*metal::saturate(line.fade);}\n"
    "fragment metal::float4 sgUpscale(metal::float4 p [[position]],metal::texture2d<float> bg [[texture(0)]],"
    "constant metal::float2 &size [[buffer(0)]]) {"
    "constexpr metal::sampler s(metal::filter::linear,metal::address::clamp_to_edge);return bg.sample(s,p.xy/size);}\n"
    "vertex metal::float4 sgFullscreen(uint i [[vertex_id]]) {return metal::float4(metal::float2((i<<1)&2u,i&2u)*2-1,0,1);}\n";

static id<MTLRenderCommandEncoder> beginPass(id<MTLCommandBuffer> command, id<MTLTexture> target, BOOL opaque) {
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = opaque ? MTLClearColorMake(.02,.02,.03,1) : MTLClearColorMake(0,0,0,0);
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    return [command renderCommandEncoderWithDescriptor:pass];
}

@implementation SGPortRenderer {
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _pipeline;
    MTLStructType *_structure;
    NSMutableData *_uniforms;
    NSArray<SGPortShaderParam *> *_params;
    NSMutableDictionary<NSNumber *, NSString *> *_textures;
    NSMutableIndexSet *_samplers;
    id<MTLSamplerState> _sampler;
    id<MTLTexture> _blank, _artwork, _lyrics;
    id<MTLTexture> _sound, _previous, _text, _map, _background;
    id<MTLRenderPipelineState> _mapPass, _backPass, _upscale;
    id<MTLRenderPipelineState> _statePass;
    id<MTLTexture> _state, _nextState, _images[4];
    simd_float4 _lyricLines[4], _lyricWords[96];
    float _lyricsTiming, _imageReady[4];
    BOOL _linePass, _prism;
    float _textAspect[4];
    NSString *_track;
    NSArray *_labels;
    UIImage *_image;
    NSString *_line;
    UIColor *_colors[4];
}

- (instancetype)initWithShader:(SGPortShader *)shader {
    if (!(self = [super init])) return nil;
    _device = MTLCreateSystemDefaultDevice();
    _queue = [_device newCommandQueue];
    if (!_queue) {
        _problem = @"Metal command queue unavailable.";
        return self;
    }
    _params = shader.params;
    _textures = [NSMutableDictionary dictionary];
    _samplers = [NSMutableIndexSet indexSet];
    NSError *error = nil;
    _linePass = shader.linePass;
    _prism = shader.builtInPrism;
    _backgroundScale = shader.backgroundScale ?: 1;
    NSString *source = _linePass ? [shader.source stringByAppendingString:auxiliary] : shader.source;
    id<MTLLibrary> library = [_device newLibraryWithSource:source options:nil error:&error];
    if (!library) {
        _problem = error.localizedDescription ?: @"Metal source did not compile.";
        return self;
    }
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = _linePass ? [library newFunctionWithName:@"chromaLineVertex"] : stage(library, MTLFunctionTypeVertex, @"vertex");
    descriptor.fragmentFunction = _linePass ? [library newFunctionWithName:@"chromaLineFragment"] : stage(library, MTLFunctionTypeFragment, @"fragment");
    if (!descriptor.vertexFunction || !descriptor.fragmentFunction) {
        _problem = @"Expected a Metal vertex and fragment function.";
        return self;
    }
    MTLRenderPipelineColorAttachmentDescriptor *color = descriptor.colorAttachments[0];
    color.pixelFormat = MTLPixelFormatBGRA8Unorm;
    color.blendingEnabled = YES;
    color.sourceRGBBlendFactor = color.sourceAlphaBlendFactor = MTLBlendFactorOne;
    color.destinationRGBBlendFactor = color.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    MTLRenderPipelineReflection *reflection = nil;
    _pipeline = [_device newRenderPipelineStateWithDescriptor:descriptor
        options:MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo reflection:&reflection error:&error];
    if (!_pipeline || !reflection) {
        _problem = error.localizedDescription ?: @"Metal pipeline reflection unavailable.";
        return self;
    }
    if (_linePass) {
        [self configureLines:shader library:library descriptor:descriptor reflection:reflection];
        if (_problem) return self;
    }
    for (id<MTLBinding> binding in _linePass ? @[] : reflection.vertexBindings) {
        if (!binding.used) continue;
        _problem = @"The vertex function must generate a triangle from vertex_id alone.";
        return self;
    }
    NSArray *bindings = _linePass ? @[] : reflection.fragmentBindings;
    if (!_linePass && [library.functionNames containsObject:@"chromaStateFragment"]) {
        descriptor.fragmentFunction = [library newFunctionWithName:@"chromaStateFragment"];
        color.pixelFormat = MTLPixelFormatRGBA32Float;
        color.blendingEnabled = NO;
        MTLRenderPipelineReflection *state = nil;
        _statePass = [_device newRenderPipelineStateWithDescriptor:descriptor options:MTLPipelineOptionBindingInfo
            reflection:&state error:&error];
        if (!_statePass || !state) { _problem = error.localizedDescription ?: @"Invalid state pass."; return self; }
        bindings = [bindings arrayByAddingObjectsFromArray:state.fragmentBindings];
    }
    for (id<MTLBinding> binding in bindings) {
        if (!binding.used) continue;
        if (binding.type == MTLBindingTypeTexture) {
            id<MTLTextureBinding> texture = (id<MTLTextureBinding>)binding;
            if (texture.textureType != MTLTextureType2D || texture.arrayLength > 1 ||
                (texture.textureDataType != MTLDataTypeFloat && texture.textureDataType != MTLDataTypeHalf) ||
                binding.access != MTLBindingAccessReadOnly) {
                _problem = @"Only read-only float or half texture2d inputs are supported.";
                return self;
            }
            NSString *name = binding.name.lowercaseString ?: @"";
            if (_textures[@(binding.index)] && ![_textures[@(binding.index)] isEqual:name]) {
                _problem = @"Conflicting state texture bindings."; return self;
            }
            _textures[@(binding.index)] = name;
            if ([name isEqualToString:@"chromalyricstexture"]) _wantsLyrics = YES;
            if ([name isEqual:@"chromaprevioustexture"]) _feedback = YES;
            if ([name isEqual:@"chromacliptexture"]) _wantsClip = YES;
            if ([name isEqual:@"chromatexttexture"]) _wantsText = YES;
        } else if (binding.type == MTLBindingTypeSampler) {
            [_samplers addIndex:binding.index];
        } else if (binding.type == MTLBindingTypeBuffer && binding.index == 0) {
            id<MTLBufferBinding> buffer = (id<MTLBufferBinding>)binding;
            _structure = buffer.bufferStructType;
            if (!_structure.members.count || !buffer.bufferDataSize || binding.access != MTLBindingAccessReadOnly) {
                _problem = @"Expected a constant uniform struct at fragment buffer(0).";
                return self;
            }
            if (_uniforms && _uniforms.length != buffer.bufferDataSize) {
                _problem = @"Conflicting state frame layouts."; return self;
            }
            _uniforms = [NSMutableData dataWithLength:buffer.bufferDataSize];
        } else {
            _problem = [NSString stringWithFormat:@"Unsupported fragment binding: %@", binding.name];
            return self;
        }
    }
    _wantsWordAtlas = _wantsLyrics && [_structure memberByName:@"lyricWords"] != nil;
    for (NSNumber *slot in shader.imageFiles) {
        NSURL *url = shader.imageFiles[slot];
        NSUInteger i = slot.unsignedIntegerValue;
        if (i >= 4) continue;
        CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
        CGImageRef image = src ? CGImageSourceCreateImageAtIndex(src,0,NULL) : NULL;
        if (src) CFRelease(src);
        if (image && CGImageGetWidth(image) <= 4096 && CGImageGetHeight(image) <= 4096)
            _images[i] = [self texture:image width:CGImageGetWidth(image) height:CGImageGetHeight(image) mipmaps:YES];
        if (image) CGImageRelease(image);
        if (!_images[i]) { _problem = [@"Cannot decode " stringByAppendingString:url.lastPathComponent]; return self; }
        _imageReady[i] = 1;
    }
    if (_textures.count || _linePass) {
        _blank = [self texture:NULL width:1 height:1];
        if (!_blank) _problem = @"Could not allocate a texture.";
    }
    if (_samplers.count) {
        MTLSamplerDescriptor *sampler = [MTLSamplerDescriptor new];
        sampler.minFilter = sampler.magFilter = MTLSamplerMinMagFilterLinear;
        _sampler = [_device newSamplerStateWithDescriptor:sampler];
        if (!_sampler) _problem = @"Could not allocate a sampler.";
    }
    SGLog(@"shader port: compiled %@, %lu bytes, %lu members, %lu textures", SGShaderPortLogName(shader),
          (unsigned long)_uniforms.length, (unsigned long)_structure.members.count, (unsigned long)_textures.count);
    return self;
}

// Validate the generated contract before binding by slot. Never reinterpret
// arbitrary resources as a word-id texture or copy a short uniform record.
- (BOOL)checkLines:(MTLRenderPipelineReflection *)reflection background:(BOOL)background {
    NSArray *names = @[@"chromaGlyphTexture", @"chromaWordTexture", @"chromaLineDataTexture",
        @"chromaSoundTexture", @"chromaArtworkTexture", @"chromaPreviousTexture", @"chromaLineMapTexture"];
    for (id<MTLBinding> b in [reflection.vertexBindings arrayByAddingObjectsFromArray:reflection.fragmentBindings]) {
        if (!b.used) continue;
        if (b.type == MTLBindingTypeBuffer && b.access == MTLBindingAccessReadOnly) {
            id<MTLBufferBinding> buffer = (id)b;
            if (b.index == 0 && buffer.bufferDataSize > 0 && buffer.bufferDataSize <= 4096) {
                if (_uniforms && _uniforms.length != buffer.bufferDataSize) return NO;
                _structure = buffer.bufferStructType;
                if (!_uniforms) _uniforms = [NSMutableData dataWithLength:buffer.bufferDataSize];
            } else if (background || b.index != 1 || buffer.bufferDataSize != sizeof(SGPortLineRecord) ||
                       [buffer.bufferStructType memberByName:@"texRect"].offset != offsetof(SGPortLineRecord,texRect)) return NO;
        } else if (b.type == MTLBindingTypeTexture && b.index < names.count && [b.name isEqual:names[b.index]]) {
            id<MTLTextureBinding> t = (id)b;
            if (t.textureType != MTLTextureType2D || t.arrayLength > 1 || b.access != MTLBindingAccessReadOnly ||
                t.textureDataType != (b.index == 1 ? MTLDataTypeUInt : MTLDataTypeFloat) ||
                (background && b.index < 3)) return NO;
            _textures[@(b.index)] = b.name;
            if (b.index == 5) _feedback = YES;
        } else return NO;
    }
    return _structure && _uniforms;
}

- (void)configureLines:(SGPortShader *)shader library:(id<MTLLibrary>)library
            descriptor:(MTLRenderPipelineDescriptor *)d reflection:(MTLRenderPipelineReflection *)reflection {
    if (![self checkLines:reflection background:NO]) {
        _problem = @"Unsupported lyrics line bindings.";
        return;
    }
    NSError *error = nil;
    id<MTLFunction> lineVertex = d.vertexFunction;
    if (shader.backgroundPass) {
        d.vertexFunction = [library newFunctionWithName:@"chromaBackgroundVertex"];
        d.fragmentFunction = [library newFunctionWithName:@"chromaBackgroundFragment"];
        if (!d.vertexFunction || !d.fragmentFunction) { _problem = @"Missing lyrics background stage."; return; }
        MTLRenderPipelineReflection *back = nil;
        _backPass = [_device newRenderPipelineStateWithDescriptor:d options:MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo
            reflection:&back error:&error];
        if (!_backPass || ![self checkLines:back background:YES]) {
            _problem = error.localizedDescription ?: @"Unsupported lyrics background bindings.";
            return;
        }
        d.vertexFunction = [library newFunctionWithName:@"sgFullscreen"];
        d.fragmentFunction = [library newFunctionWithName:@"sgUpscale"];
        d.colorAttachments[0].blendingEnabled = NO;
        _upscale = [_device newRenderPipelineStateWithDescriptor:d error:&error];
        if (!_upscale) { _problem = error.localizedDescription ?: @"Cannot scale background."; return; }
    }
    if (_textures[@6]) {
        d.vertexFunction = lineVertex;
        d.fragmentFunction = [library newFunctionWithName:@"sgMap"];
        MTLRenderPipelineColorAttachmentDescriptor *color = d.colorAttachments[0];
        color.pixelFormat = MTLPixelFormatRGBA8Unorm;
        color.blendingEnabled = YES;
        color.rgbBlendOperation = color.alphaBlendOperation = MTLBlendOperationMax;
        _mapPass = [_device newRenderPipelineStateWithDescriptor:d error:&error];
        if (!_mapPass) _problem = error.localizedDescription ?: @"Cannot render lyrics map.";
    }
}

- (void)takeSound:(const float *)spectrum wave:(const float *)wave {
    if (!_textures[@3]) return;
    __fp16 values[512] = {};
    for (int i=0; i<128; i++) values[i] = spectrum[i];
    for (int i=0; i<256; i++) values[256+i] = wave[i];
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR16Float width:256 height:2 mipmapped:NO];
    // replaceRegion on a texture still being sampled by a previous frame races the GPU.
    _sound = [_device newTextureWithDescriptor:desc];
    [_sound replaceRegion:MTLRegionMake2D(0,0,256,2) mipmapLevel:0 withBytes:values bytesPerRow:512];
}

// Downsample the original CGImage once, independently of whether a host has its final bounds yet.
- (id<MTLTexture>)texture:(CGImageRef)image width:(NSUInteger)width height:(NSUInteger)height {
    return [self texture:image width:width height:height mipmaps:NO];
}

- (id<MTLTexture>)texture:(CGImageRef)image width:(NSUInteger)width height:(NSUInteger)height mipmaps:(BOOL)mips {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 4 * width, space,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!context) return nil;
    CGRect rect = CGRectMake(0, 0, width, height);
    CGContextClearRect(context, rect);
    if (image) CGContextDrawImage(context, rect, image);
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:width height:height mipmapped:NO];
    descriptor.usage = MTLTextureUsageShaderRead;
    if (mips) descriptor.mipmapLevelCount = 1+(NSUInteger)floor(log2(MAX(width,height)));
    id<MTLTexture> texture = [_device newTextureWithDescriptor:descriptor];
    [texture replaceRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0
                 withBytes:CGBitmapContextGetData(context) bytesPerRow:4 * width];
    CGContextRelease(context);
    if (texture.mipmapLevelCount > 1) {
        id<MTLCommandBuffer> command = [_queue commandBuffer];
        id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
        [blit generateMipmapsForTexture:texture];
        [blit endEncoding];
        [command commit];
    }
    return texture;
}

- (void)takeFeed:(SGShaderPortFeed *)feed {
    if (_track != feed.trackURI && ![_track isEqual:feed.trackURI]) {
        _track = feed.trackURI;
        _previous = nil;
        _state = _nextState = nil;
    }
    if (_wantsText && _labels != feed.labels && ![_labels isEqual:feed.labels]) {
        _labels = feed.labels.copy;
        _text = nil;
        memset(_textAspect,0,sizeof(_textAspect));
        if (_labels.count) {
            UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
            format.scale = 1;
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1536,288) format:format];
            UIImage *image = [r imageWithActions:^(UIGraphicsImageRendererContext *context) {
                for (int i=0; i<MIN(3,_labels.count); i++) {
                    NSString *label = _labels[i];
                    if (!label.length) continue;
                    NSDictionary *a = @{NSFontAttributeName:[UIFont boldSystemFontOfSize:72],NSForegroundColorAttributeName:UIColor.whiteColor};
                    CGFloat width = [label sizeWithAttributes:a].width;
                    if (width > 1536) a = @{NSFontAttributeName:[UIFont boldSystemFontOfSize:MAX(1,72*1536/width)],NSForegroundColorAttributeName:UIColor.whiteColor};
                    CGSize size = [label sizeWithAttributes:a];
                    _textAspect[i] = size.width/96;
                    [label drawAtPoint:CGPointMake(0,96*i+(96-size.height)/2) withAttributes:a];
                }
            }];
            if (image.CGImage) _text = [self texture:image.CGImage width:1536 height:288];
        }
    }
    _colors[0] = feed.accent;
    _colors[1] = feed.color0 ?: feed.accent;
    _colors[2] = feed.color1 ?: feed.accent;
    _colors[3] = feed.color2 ?: feed.accent;
    if (_image == feed.artwork) return;
    _image = feed.artwork;
    CGImageRef image = _image.CGImage;
    _artwork = image && _textures.count ? [self texture:image width:512 height:512] : nil;
}

// A transparent image of the sung line, separate from the karaoke controls and their gestures.
- (void)takeLyrics:(NSString *)line {
    if (!_wantsLyrics || line == _line || [_line isEqualToString:line]) return;
    _line = [line copy];
    _lyrics = nil;
    if (!line.length) return;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(512, 512) format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
        style.alignment = NSTextAlignmentCenter;
        NSDictionary *attributes = @{NSFontAttributeName: [UIFont boldSystemFontOfSize:32],
            NSForegroundColorAttributeName: UIColor.whiteColor, NSParagraphStyleAttributeName: style};
        CGRect box = [line boundingRectWithSize:CGSizeMake(480, 480) options:NSStringDrawingUsesLineFragmentOrigin
                                    attributes:attributes context:nil];
        [line drawInRect:CGRectMake(16, floor((512 - box.size.height) / 2), 480, ceil(box.size.height)) withAttributes:attributes];
    }];
    _lyrics = [self texture:image.CGImage width:512 height:512];
}

- (void)takeLyricRows:(NSArray<NSArray<SGPortWord *> *> *)rows timing:(float)timing {
    memset(_lyricLines,0,sizeof(_lyricLines));
    memset(_lyricWords,0,sizeof(_lyricWords));
    _lyricsTiming = timing;
    _lyrics = nil;
    if (!_wantsWordAtlas || !rows.count) return;
    const size_t width = 3072, h = 96;
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(NULL,width,h*4,8,width,gray,(CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!ctx) return;
    CGContextSetGrayFillColor(ctx,1,1);
    CTFontRef face = CTFontCreateUIFontForLanguage(kCTFontUIFontEmphasizedSystem,68,NULL);
    NSDictionary *attrs = @{(id)kCTFontAttributeName:(__bridge id)face,(id)kCTForegroundColorFromContextAttributeName:@YES};
    BOOL any = NO;
    for (NSUInteger row=0; row<MIN(4,rows.count); row++) {
        NSArray<SGPortWord *> *words = rows[row];
        if (!words.count) continue;
        NSMutableString *text = [NSMutableString string];
        NSUInteger count = MIN(24,words.count);
        CFIndex starts[24] = {}, ends[24] = {};
        for (NSUInteger i=0; i<words.count; i++) {
            SGPortWord *w = words[i];
            if (i && !w.flags) [text appendString:@" "];
            if (i<24) starts[i] = text.length;
            [text appendString:w.text ?: @""];
            ends[MIN(i,23)] = text.length;
        }
        if (!text.length) continue;
        NSAttributedString *attributed = [[NSAttributedString alloc] initWithString:text attributes:attrs];
        CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attributed);
        CGFloat length = CTLineGetTypographicBounds(line,NULL,NULL,NULL);
        CGFloat scale = MIN(1,(width-8)/MAX(1,length));
        CGContextSetTextMatrix(ctx,CGAffineTransformMakeScale(scale,1));
        CGContextSetTextPosition(ctx,4,(3-row)*h+(h-CTFontGetAscent(face)+CTFontGetDescent(face))*.5);
        CTLineDraw(line,ctx);
        _lyricLines[row] = (simd_float4){words.firstObject.start,words.lastObject.end,(length*scale+8)/h,count};
        for (NSUInteger i=0;i<count;i++) {
            CGFloat x = CTLineGetOffsetForStringIndex(line,starts[i],NULL);
            CGFloat y = CTLineGetOffsetForStringIndex(line,ends[i],NULL);
            _lyricWords[row*24+i] = (simd_float4){(4+MIN(x,y)*scale)/h,(4+MAX(x,y)*scale)/h,
                words[i].start,i+1 == count ? words.lastObject.end : words[i].end};
        }
        CFRelease(line);
        any = YES;
    }
    CFRelease(face);
    if (any) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
            width:width height:h*4 mipmapped:NO];
        _lyrics = [_device newTextureWithDescriptor:d];
        [_lyrics replaceRegion:MTLRegionMake2D(0,0,width,h*4) mipmapLevel:0 withBytes:CGBitmapContextGetData(ctx) bytesPerRow:width];
    }
    CGContextRelease(ctx);
}

// Naga wraps fixed-size arrays as struct { float4 inner[N]; }. Some native MSL
// sources expose a plain array or a single vector instead.
- (void)array:(NSString *)name values:(const float *)values count:(NSUInteger)count {
    MTLStructMember *m = [_structure memberByName:name];
    if (!m) return;
    NSUInteger offset = m.offset;
    if (m.dataType == MTLDataTypeStruct) {
        m = [m.structType memberByName:@"inner"];
        offset += m.offset;
    }
    if (m.dataType != MTLDataTypeArray) { [self write:name values:values]; return; }
    MTLArrayType *a = m.arrayType;
    NSUInteger lanes = a.elementType == MTLDataTypeFloat4 ? 4 : a.elementType == MTLDataTypeFloat ? 1 : 0;
    for (NSUInteger i=0; lanes && i<a.arrayLength && i*lanes<count; i++) {
        NSUInteger at = offset+i*a.stride, length = MIN(lanes,count-i*lanes)*sizeof(float);
        if (at+length <= _uniforms.length) memcpy((char *)_uniforms.mutableBytes+at,values+i*lanes,length);
    }
}

- (void)write:(NSString *)name values:(const float[4])values {
    MTLStructMember *member = [_structure memberByName:name];
    if (!member) return;
    NSUInteger offset = member.offset;
    MTLDataType type = member.dataType;
    if (offset >= _uniforms.length) return;
    void *destination = (char *)_uniforms.mutableBytes + offset;
    NSUInteger room = _uniforms.length - offset;
    if (type == MTLDataTypeBool) {
        *(uint8_t *)destination = values[0] != 0;
    } else if ((type == MTLDataTypeInt || type == MTLDataTypeUInt) && room >= 4) {
        int32_t n = type == MTLDataTypeUInt ? MAX(0.f, values[0]) : values[0];
        memcpy(destination, &n, sizeof(n));
    } else if (type >= MTLDataTypeFloat && type <= MTLDataTypeFloat4) {
        NSUInteger bytes = (type - MTLDataTypeFloat + 1) * sizeof(float);
        if (bytes <= room) memcpy(destination, values, bytes);
    }
}

- (void)fill:(SGPortFrame)f {
    memset(_uniforms.mutableBytes, 0, _uniforms.length);
    float width = f.size.width, height = f.size.height;
    float level = (f.bass + f.mid + f.treble) / 3;
#define PUT(key, ...) [self write:@key values:(const float[4]){__VA_ARGS__}]
    PUT("time", f.time);
    if (_prism) {
        PUT("aspect", width / MAX(1.f, height));
        PUT("bass", f.bass);
        return;
    }
    PUT("deltaTime", f.delta);
    PUT("aspect", width / MAX(1.f, height));
    PUT("aspectRatio", width / MAX(1.f, height));
    PUT("pixelsPerPoint", f.scale);
    PUT("focus", _linePass ? f.focusLine : (f.focusX ?: .5f), f.focusY ?: .5f);
    PUT("focusRadius", f.focusRadius ?: .4f);
    PUT("clipReady", _clip != nil);
    PUT("textReady", _text != nil);
    [self write:@"textAspect" values:_textAspect];
    PUT("tilt",f.tiltX,f.tiltY);
    PUT("tiltSmooth",f.tiltX,f.tiltY);
    PUT("levelSmooth",level);
    PUT("bassSmooth",f.bass);
    PUT("pinch",1);
    PUT("sinceTouch",f.tapCount ? f.tapAge : 10000);
    PUT("tap",f.tapX,f.tapY,f.tapCount ? f.tapAge : 10000,f.tapStreak);
    PUT("tapElement",-1);
    if ([_structure memberByName:@"elementRects"] && width > 0 && height > 0) {
        simd_float4 rects[32] = {}, states[32] = {};
        float radius = (f.focusRadius ?: .4f)*MIN(width,height)*.5f;
        float x = radius/width, y = radius/height, bottom = (f.focusY ?: .5f)-y;
        rects[0] = (simd_float4){(f.focusX ?: .5f)-x,bottom,2*x,2*y};
        // Approximate portrait text and transport bands relative to the live cover.
        if (height > width && bottom > .08f) {
            rects[1] = (simd_float4){.06,bottom*.78,.78,bottom*.13};
            rects[2] = (simd_float4){.06,bottom*.68,.78,bottom*.09};
            rects[6] = (simd_float4){.06,bottom*.59,.88,bottom*.025};
            rects[20] = (simd_float4){.05,bottom*.20,.90,bottom*.28};
            float centers[] = {.5,.30,.70,.11,.89};
            for (int i=0;i<5;i++) rects[10+i] = (simd_float4){centers[i]-.07,bottom*.23,.14,bottom*.22};
        }
        for (int i=0;i<32;i++) states[i] = (simd_float4){rects[i].z>0,0,0,10000};
        states[0].z = states[10].z = f.playing;
        states[6].z = f.duration > 0 ? f.position/f.duration : 0;
        [self array:@"elementRects" values:(const float *)rects count:128];
        [self array:@"elementStates" values:(const float *)states count:128];
    }
    PUT("tapCount",f.tapCount);
    PUT("newTaps",f.newTaps);
    [self write:@"imageReady" values:_imageReady];
    PUT("imagesReady",_imageReady[0] || _imageReady[1] || _imageReady[2] || _imageReady[3]);
    PUT("lyricsReady",_lyrics != nil);
    PUT("lyricsTiming",_lyricsTiming);
    PUT("lyricIndex",f.focusLine);
    PUT("lyricCount",f.lineCount);
    [self array:@"lyricLines" values:(const float *)_lyricLines count:16];
    [self array:@"lyricWords" values:(const float *)_lyricWords count:384];
    PUT("gyro",f.gyro.x,f.gyro.y,f.gyro.z,f.gyro.w);
    PUT("motion",f.motion);
    PUT("sinceTrackChange",f.sinceTrackChange);
    PUT("trackSeed",f.trackSeed);
    PUT("beat",f.beat);
    PUT("beatCount",f.beatCount);
    PUT("beatPhase",f.beatPhase);
    PUT("beatConfidence",f.beatConfidence);
    PUT("bpm",f.bpm);
    PUT("heard",level > .001);
    PUT("safeArea",f.safeArea.x,f.safeArea.y,f.safeArea.z,f.safeArea.w);
    CGRect stage = _backdrop && f.scale > 0 && !CGRectIsEmpty(_stagePixels)
        ? CGRectApplyAffineTransform(_stagePixels, CGAffineTransformMakeScale(1/f.scale, 1/f.scale))
        : CGRectMake(0, 0, width, height);
    PUT("column",stage.origin.x+f.margin,stage.origin.y,MAX(0,stage.size.width-2*f.margin),stage.size.height);
    PUT("anchor",f.anchor);
    PUT("em",f.em);
    PUT("timing",f.timing);
    PUT("inBreak",f.inBreak);
    PUT("dim",.55);
    PUT("glow",1);
    PUT("fade",1);
    PUT("backgroundScale",_backgroundScale);
    [self array:@"key" values:f.keys count:12];
    if (_linePass) {
        simd_float4 rects[16] = {}, lines[16] = {};
        NSUInteger count = MIN(16,_lines.count);
        for (NSUInteger i=0; i<count; i++) {
            SGPortLineRecord l = _lines[i].record;
            rects[i] = l.rect;
            lines[i] = (simd_float4){l.index,l.distance,l.state,l.opacity};
        }
        PUT("sightCount",count);
        [self array:@"sightRects" values:(const float *)rects count:64];
        [self array:@"sightLines" values:(const float *)lines count:64];
    }
    PUT("frame", 0, 0, 1, 1);
    PUT("frameIndex", f.index);
    PUT("resolution", width * f.scale, height * f.scale, f.scale);
    PUT("viewSize", width, height);
    PUT("pixelRatio", f.scale);
    PUT("position", f.position);
    PUT("duration", f.duration);
    PUT("progress", f.duration > 0 ? MIN(1, MAX(0, f.position / f.duration)) : 0);
    PUT("playing", f.playing);
    PUT("rate", f.rate);
    PUT("reduceMotion", f.reduceMotion);
    PUT("landscape", width > height);
    PUT("artworkReady", _image != nil);
    PUT("backgroundOn", !_linePass || _backPass != nil);
    PUT("strength", 1);
    PUT("brightness", 1);
    PUT("bass", f.bass);
    PUT("mid", f.mid);
    PUT("treble", f.treble);
    PUT("level", level);
    PUT("energy", level);
    PUT("lineCount", f.lineCount);
    PUT("focusLine", f.focusLine);
    PUT("sinceLineChange", f.sinceLine);
    PUT("nextLineIn", f.nextLineIn);
    PUT("sungColor", 1, 1, 1, 1);
    PUT("unsungColor", .6, .6, .6, 1);
    NSString *names[] = {@"accent", @"color0", @"color1", @"color2"};
    for (int i = 0; i < 4; i++) {
        CGFloat r = .22, g = .8, b = .45, a = 1;
        [_colors[i] getRed:&r green:&g blue:&b alpha:&a];
        [self write:names[i] values:(const float[4]){r, g, b, a}];
        if (i) [self write:[names[i] stringByAppendingString:@"_"] values:(const float[4]){r,g,b,a}];
    }
    float slots[32] = {};
    for (SGPortShaderParam *param in _params) {
        NSUInteger i = param.slot;
        if (param.color && i <= 29) {
            unsigned rgb = (unsigned)param.value;
            for (int j=0; j<3; j++) slots[i+j] = ((rgb >> (16-8*j)) & 255)/255.f;
        } else if (i < 32) slots[i] = param.value;
    }
    [self array:@"paramSlots" values:slots count:16];
    [self array:@"paramSlots2" values:slots+16 count:16];
    [self array:@"paramSlotsMore" values:slots+16 count:16];
#undef PUT
}

- (id<MTLTexture>)reuse:(id<MTLTexture>)old width:(NSUInteger)w height:(NSUInteger)h format:(MTLPixelFormat)format {
    if (old && old.width == w && old.height == h) return old;
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:NO];
    d.storageMode = MTLStorageModePrivate;
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    return [_device newTextureWithDescriptor:d];
}

- (void)bindFrame:(id<MTLRenderCommandEncoder>)encoder {
    [encoder setVertexBytes:_uniforms.bytes length:_uniforms.length atIndex:0];
    [encoder setFragmentBytes:_uniforms.bytes length:_uniforms.length atIndex:0];
    [encoder setFragmentTexture:_sound ?: _blank atIndex:3];
    [encoder setFragmentTexture:_artwork ?: _blank atIndex:4];
    [encoder setFragmentTexture:_previous ?: _blank atIndex:5];
    [encoder setFragmentTexture:_map ?: _blank atIndex:6];
}

- (void)drawLines:(id<MTLRenderCommandEncoder>)encoder map:(BOOL)map {
    [encoder setRenderPipelineState:map ? _mapPass : _pipeline];
    if (map) [encoder setVertexBytes:_uniforms.bytes length:_uniforms.length atIndex:0];
    else [self bindFrame:encoder];
    for (SGPortLine *item in _lines) {
        SGPortLineRecord line = item.record;
        [encoder setVertexBytes:&line length:sizeof(line) atIndex:1];
        [encoder setFragmentBytes:&line length:sizeof(line) atIndex:1];
        [encoder setFragmentTexture:item.glyphs atIndex:0];
        [encoder setFragmentTexture:item.words atIndex:1];
        [encoder setFragmentTexture:item.data atIndex:2];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    }
}

- (BOOL)encodeLines:(id<MTLCommandBuffer>)cmd target:(id<MTLTexture>)target {
    id<MTLTexture> canvas = _backdrop ?: target;
    NSUInteger w = canvas.width, h = canvas.height;
    if (_mapPass) {
        _map = [self reuse:_map width:(w+3)/4 height:(h+3)/4 format:MTLPixelFormatRGBA8Unorm];
        if (!_map) return NO;
        id<MTLRenderCommandEncoder> map = beginPass(cmd,_map,NO);
        if (!map) return NO;
        [self drawLines:map map:YES];
        [map endEncoding];
    }
    if (_backPass) {
        _background = [self reuse:_background width:ceil(w*_backgroundScale) height:ceil(h*_backgroundScale) format:target.pixelFormat];
        if (!_background) return NO;
        id<MTLRenderCommandEncoder> back = beginPass(cmd,_background,NO);
        if (!back) return NO;
        [back setRenderPipelineState:_backPass];
        [self bindFrame:back];
        [back drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [back endEncoding];
    }
    id<MTLRenderCommandEncoder> encoder = beginPass(cmd,canvas,NO);
    if (!encoder) return NO;
    if (_backPass) {
        simd_float2 size = {w,h};
        [encoder setRenderPipelineState:_upscale];
        [encoder setFragmentBytes:&size length:sizeof(size) atIndex:0];
        [encoder setFragmentTexture:_background atIndex:0];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
    if (_backdrop) {
        [encoder endEncoding];
        encoder = beginPass(cmd,target,NO);
        if (!encoder) return NO;
        // Fragment [[position]] must stay in the same full-screen coordinates
        // as the line map. Clip the words without shifting their viewport.
        CGRect clip = CGRectIntersection(CGRectIntegral(_stagePixels),CGRectMake(0,0,target.width,target.height));
        if (CGRectIsEmpty(clip)) { [encoder endEncoding]; return YES; }
        [encoder setScissorRect:(MTLScissorRect){clip.origin.x,clip.origin.y,clip.size.width,clip.size.height}];
    }
    [self drawLines:encoder map:NO];
    [encoder endEncoding];
    return YES;
}

- (BOOL)encodePlayer:(id<MTLCommandBuffer>)command target:(id<MTLTexture>)target opaque:(BOOL)opaque pipeline:(id<MTLRenderPipelineState>)pipeline {
    id<MTLRenderCommandEncoder> encoder = beginPass(command,target,opaque);
    if (!encoder) return NO;
    [encoder setRenderPipelineState:pipeline];
    if (_uniforms.length) {
        // Snapshot the bytes. A later display tick must not overwrite an in-flight GPU read.
        if (_uniforms.length <= 4096) [encoder setFragmentBytes:_uniforms.bytes length:_uniforms.length atIndex:0];
        else {
            id<MTLBuffer> buffer = [_device newBufferWithBytes:_uniforms.bytes length:_uniforms.length options:MTLResourceStorageModeShared];
            if (!buffer) { [encoder endEncoding]; return NO; }
            [encoder setFragmentBuffer:buffer offset:0 atIndex:0];
        }
    }
    for (NSNumber *slot in _textures) {
        NSString *name = _textures[slot];
        id<MTLTexture> texture = nil;
        if ([name hasPrefix:@"art"] || [name hasPrefix:@"base"] || [name hasPrefix:@"photo"]) texture = _artwork;
        if ([name isEqualToString:@"chromalyricstexture"]) texture = _lyrics;
        if ([name isEqual:@"chromacovertexture"] || [name isEqual:@"chromaartworktexture"]) texture = _artwork;
        if ([name isEqual:@"chromacliptexture"]) texture = _clip ?: _artwork;
        if ([name isEqual:@"chromasoundtexture"]) texture = _sound;
        if ([name isEqual:@"chromatexttexture"]) texture = _text;
        if ([name isEqual:@"chromaprevioustexture"]) texture = _previous;
        if ([name isEqual:@"chromastatetexture"]) texture = _state;
        if ([name hasPrefix:@"chromaimage"] && slot.unsignedIntegerValue >= 12 && slot.unsignedIntegerValue < 16)
            texture = _images[slot.unsignedIntegerValue-12];
        [encoder setFragmentTexture:texture ?: _blank atIndex:slot.unsignedIntegerValue];
    }
    [_samplers enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
        [encoder setFragmentSamplerState:self->_sampler atIndex:index];
    }];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
    return YES;
}

- (NSUInteger)rest {
    _previous = _state = _nextState = _map = _background = _lyrics = nil;
    _line = nil;
    NSUInteger bytes = 0;
    for (int i = 0; i < 4; i++) bytes += _images[i].allocatedSize;
    return bytes;
}

- (id<MTLCommandBuffer>)draw:(SGPortFrame)frame into:(id<MTLTexture>)target opaque:(BOOL)opaque {
    if (!target || !_pipeline || _problem) return nil;
    id<MTLCommandBuffer> command = [_queue commandBuffer];
    id<MTLTexture> history = _backdrop ?: target;
    if (_feedback) {
        id<MTLTexture> old = _previous;
        _previous = [self reuse:old width:history.width height:history.height format:history.pixelFormat];
        if (!_previous) return nil;
        if (old != _previous) [beginPass(command,_previous,NO) endEncoding];
    }
    if (_uniforms.length) [self fill:frame];
    if (_statePass) {
        if (!_state) {
            _state = [self reuse:nil width:16 height:1 format:MTLPixelFormatRGBA32Float];
            _nextState = [self reuse:nil width:16 height:1 format:MTLPixelFormatRGBA32Float];
            if (!_state || !_nextState) return nil;
            [beginPass(command,_state,NO) endEncoding];
        }
        if (![self encodePlayer:command target:_nextState opaque:NO pipeline:_statePass]) return nil;
        id<MTLTexture> old = _state;
        _state = _nextState;
        _nextState = old;
    }
    if (_linePass ? ![self encodeLines:command target:target] : ![self encodePlayer:command target:target opaque:opaque pipeline:_pipeline]) return nil;
    // All reads precede this copy on the same queue, including when several frames are in flight.
    if (_feedback) {
        id<MTLBlitCommandEncoder> copy = [command blitCommandEncoder];
        if (!copy) return nil;
        [copy copyFromTexture:history toTexture:_previous];
        [copy endEncoding];
    }
    return command;
}
@end
