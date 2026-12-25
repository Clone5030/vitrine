// The audio effects' filter code reads files people import (AutoEq's GraphicEQ, ViPER DDC), so what
// SGDSPFilters.h promises about them is checked here, along with the equalizer meeting its band gains.
// The file is plain C apart from its vDSP calls, which scripts/tests/shim stands in for.
//   cc -std=c11 -Wall -Werror -I scripts/tests/shim -Wno-deprecated -Wno-unknown-pragmas scripts/tests/dsp-filters.c -lm
#define _DEFAULT_SOURCE
#include <assert.h>
#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include "../../tweak/Sources/Shared/AudioEffects/SGDSPFilters.m"

static bool near(double a, double b, double tolerance) { return fabs(a - b) <= tolerance; }

static bool isStable(const SGBiquad *q) { return fabs(q->a2) < 1 && fabs(q->a1) < 1 + q->a2; }

static void graphicEq(void) {
    SGDSPGraphicCurve curve;

    // Points come out sorted by frequency, out-of-range gains clamped to -60..30 dB.
    assert(SGDSPParseGraphicEq("GraphicEQ: 1000 2.5; 20 -1.2; 20000 99; 100 -80; 500 0", &curve));
    assert(curve.count == 5);
    for (int i = 1; i < curve.count; i++) assert(curve.frequencies[i - 1] < curve.frequencies[i]);
    assert(curve.frequencies[0] == 20 && curve.gains[0] == -1.2);
    assert(curve.frequencies[1] == 100 && curve.gains[1] == -60);
    assert(curve.frequencies[3] == 1000 && curve.gains[3] == 2.5);
    assert(curve.frequencies[4] == 20000 && curve.gains[4] == 30);

    // Flat past the ends, straight between points on a log frequency axis.
    assert(SGDSPGraphicEqAt(&curve, 1) == -1.2 && SGDSPGraphicEqAt(&curve, 20) == -1.2);
    assert(SGDSPGraphicEqAt(&curve, 20000) == 30 && SGDSPGraphicEqAt(&curve, 96000) == 30);
    assert(near(SGDSPGraphicEqAt(&curve, sqrt(500.0 * 1000)), 1.25, 1e-9));
    assert(near(SGDSPGraphicEqAt(&curve, 500 * pow(2, 0.25)), 0.625, 1e-9));
    SGDSPFreeGraphicEq(&curve);
    assert(!curve.frequencies && !curve.gains && !curve.count);

    // A frequency given twice keeps one point, with the gain given last.
    assert(SGDSPParseGraphicEq("graphiceq: 20 1; 50 2; 50 3; 80 4", &curve));
    assert(curve.count == 3 && curve.frequencies[1] == 50 && curve.gains[1] == 3);
    SGDSPFreeGraphicEq(&curve);

    // A file of AutoEq's size, every frequency given twice: one point each, with the gain given last, whether
    // or not the C library's qsort keeps equal points in order.
    char *text = malloc(64 * 1024);
    assert(text);
    int at = snprintf(text, 64 * 1024, "GraphicEQ:");
    for (int i = 0; i < 300; i++) {
        double frequency = 20 * pow(1000, i / 299.0);
        at += snprintf(text + at, 64 * 1024 - at, " %.4f %d; %.4f %d;", frequency, -i % 7, frequency, i % 11);
    }
    assert(SGDSPParseGraphicEq(text, &curve));
    assert(curve.count == 300);
    for (int i = 0; i < 300; i++) assert(curve.gains[i] == i % 11);
    SGDSPFreeGraphicEq(&curve);
    free(text);

    // Only a GraphicEQ line is read: AutoEq's other formats, and nothing at all, are turned down.
    assert(!SGDSPParseGraphicEq("Preamp: -6.2 dB", &curve) && !curve.count);
    assert(!SGDSPParseGraphicEq("Filter 1: ON PK Fc 105 Hz Gain 2.0 dB Q 0.70", &curve) && !curve.count);
    assert(!SGDSPParseGraphicEq("Equalizer: 20 1; 40 2", &curve) && !curve.count);
    assert(!SGDSPParseGraphicEq("GraphicEQ:", &curve) && !curve.count);
    assert(!SGDSPParseGraphicEq("", &curve) && !SGDSPParseGraphicEq(NULL, &curve));
    // A point with no gain ends the list; a negative frequency is left out.
    assert(SGDSPParseGraphicEq("GraphicEQ: -5 3; 20 1; 40", &curve));
    assert(curve.count == 1 && curve.frequencies[0] == 20 && curve.gains[0] == 1);
    SGDSPFreeGraphicEq(&curve);

    // With no FFT the minimum phase design reports out of memory, and leaves nothing allocated.
    assert(SGDSPParseGraphicEq("GraphicEQ: 20 0; 20000 0", &curve));
    int taps = -1;
    assert(!SGDSPDesignGraphicEq(&curve, 48000, &taps) && taps == -1);
    SGDSPFreeGraphicEq(&curve);
}

static void ddc(void) {
    SGDSPDDC parsed;
    char error[160];

    // The feedback as ViPER files it, added to the output: read with its sign turned, so the filter is stable.
    const char *added = "# a peak\nSR_44100:1.01,-1.8,0.80,1.8,-0.81\nSR_48000:1.0,-1.7,0.72,1.7,-0.73\n";
    assert(SGDSPParseDDC(added, &parsed, error, sizeof error));
    assert(parsed.counts[0] == 1 && parsed.counts[1] == 1);
    SGBiquad first = parsed.sections[0][0];
    assert(first.b0 == 1.01 && first.b1 == -1.8 && first.b2 == 0.80);
    assert(first.a1 == -1.8 && first.a2 == 0.81 && isStable(&first));
    assert(isStable(&parsed.sections[1][0]));
    SGDSPFreeDDC(&parsed);
    assert(!parsed.sections[0] && !parsed.sections[1]);

    // The same filters with the feedback written to be subtracted read the same.
    const char *subtracted = "SR_44100:1.01,-1.8,0.80,-1.8,0.81\nSR_48000:1.0,-1.7,0.72,-1.7,0.73\n";
    assert(SGDSPParseDDC(subtracted, &parsed, error, sizeof error));
    assert(parsed.sections[0][0].a1 == first.a1 && parsed.sections[0][0].a2 == first.a2);
    assert(isStable(&parsed.sections[1][0]));

    // At its own rates the file's filters as they are; elsewhere the nearer set, warped, which keeps the gain at
    // DC and at Nyquist.
    int count = 0;
    SGBiquad *at = SGDSPDDCFor(&parsed, 44100, &count);
    assert(at && count == 1 && memcmp(at, &parsed.sections[0][0], sizeof *at) == 0);
    free(at);
    at = SGDSPDDCFor(&parsed, 48000, &count);
    assert(at && count == 1 && memcmp(at, &parsed.sections[1][0], sizeof *at) == 0);
    free(at);
    at = SGDSPDDCFor(&parsed, 96000, &count);
    assert(at && count == 1 && isStable(at));
    assert(near(SGBiquadGainDB(at, 1, 96000, 1e-3), SGBiquadGainDB(parsed.sections[1], 1, 48000, 1e-3), 1e-6));
    assert(near(SGBiquadGainDB(at, 1, 96000, 48000), SGBiquadGainDB(parsed.sections[1], 1, 48000, 24000), 1e-6));
    free(at);
    SGDSPFreeDDC(&parsed);

    // Several filters a set, whatever separates the numbers.
    assert(SGDSPParseDDC("SR_44100:\n1 0 0 0.1 0.1\n1;0;0;0.2;0.1\nSR_48000:\n1,0,0,0.1,0.1\n1,0,0,0.2,0.1\n", &parsed, error, sizeof error));
    assert(parsed.counts[0] == 2 && parsed.counts[1] == 2);
    SGDSPFreeDDC(&parsed);

    // Not a DDC file: a set missing, no numbers, or a filter short of five numbers.
    const char *notDDC[] = {
        "SR_44100:1,0,0,0,0\n",
        "SR_48000:1,0,0,0,0\n",
        "SR_44100:\nSR_48000:1,0,0,0,0\n",
        "SR_44100:1,0,0,0,0,1\nSR_48000:1,0,0,0,0\n",
        "GraphicEQ: 20 1; 40 2",
        "",
    };
    for (size_t i = 0; i < sizeof notDDC / sizeof *notDDC; i++) {
        error[0] = 0;
        assert(!SGDSPParseDDC(notDDC[i], &parsed, error, sizeof error));
        assert(strstr(error, "Not a ViPER DDC file") && !parsed.sections[0] && !parsed.sections[1]);
    }

    // Unstable however the feedback is read.
    error[0] = 0;
    assert(!SGDSPParseDDC("SR_44100:1,0,0,0,1.5\nSR_48000:1,0,0,0,0\n", &parsed, error, sizeof error));
    assert(strstr(error, "not stable") && !parsed.sections[0] && !parsed.sections[1]);
    // A short error buffer gets as much as fits, ended.
    char brief[8];
    assert(!SGDSPParseDDC("", &parsed, brief, sizeof brief) && strlen(brief) == sizeof brief - 1);
    assert(!SGDSPParseDDC("", &parsed, NULL, 0));
}

static void equalizer(void) {
    double frequencies[15];
    SGDSPLogFrequencies(15, frequencies);
    assert(near(frequencies[0], 20, 1e-9) && near(frequencies[14], 20000, 1e-6));

    static const double presets[][15] = {
        {0},
        {6, 5, 4, 3, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0},
        {5, 4, 3, 1, 0, -1, -2, -2, -2, -1, 0, 1, 3, 4, 5},
        {-6, 6, -6, 6, -6, 6, -6, 6, -6, 6, -6, 6, -6, 6, -6},
        {12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12},
        {0, 0, 0, 0, 0, 0, 0, -12, 0, 0, 0, 0, 0, 0, 0},
    };
    static const double rates[] = {44100, 48000, 96000};
    for (size_t r = 0; r < sizeof rates / sizeof *rates; r++)
        for (size_t p = 0; p < sizeof presets / sizeof *presets; p++) {
            SGBiquad bands[15];
            SGDSPDesignEqualizer(rates[r], frequencies, presets[p], bands);
            for (int i = 0; i < 15; i++) {
                assert(isStable(&bands[i]));
                double gain = SGBiquadGainDB(bands, 15, rates[r], frequencies[i]);
                if (!near(gain, presets[p][i], 1e-3)) {
                    fprintf(stderr, "equalizer at %.0f Hz, preset %zu: band %d at %.1f Hz is %.4f dB, not %.1f\n",
                            rates[r], p, i, frequencies[i], gain, presets[p][i]);
                    assert(0);
                }
            }
        }

    // A band at or over 0.46 of the rate stays flat; the others still meet their gains.
    const double gains[15] = {3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 9};
    SGBiquad bands[15];
    SGDSPDesignEqualizer(32000, frequencies, gains, bands);
    assert(frequencies[14] >= 0.46 * 32000 && frequencies[13] < 0.46 * 32000);
    assert(bands[14].b0 == 1 && bands[14].b1 == 0 && bands[14].b2 == 0 && bands[14].a1 == 0 && bands[14].a2 == 0);
    for (int i = 0; i < 14; i++) assert(near(SGBiquadGainDB(bands, 15, 32000, frequencies[i]), 3, 1e-3));

    // A flat band hands samples on unchanged.
    float left[64], right[64];
    for (int i = 0; i < 64; i++) left[i] = (float)sin(i * 0.3), right[i] = (float)cos(i * 0.7);
    SGBiquadState states[2][15] = {{{0}}};
    SGDSPDesignEqualizer(48000, frequencies, presets[0], bands);
    SGBiquadRun(bands, states[0], states[1], 15, left, right, 64);
    for (int i = 0; i < 64; i++) assert(near(left[i], (float)sin(i * 0.3), 1e-6) && near(right[i], (float)cos(i * 0.7), 1e-6));
}

int main(void) {
    graphicEq();
    ddc();
    equalizer();
    puts("dsp filters: GraphicEQ and DDC reading, equalizer band gains");
    return 0;
}
