// An original 128 bpm stereo score. All events are in beats or master frames.
// The mix has no samples, plugins, external wavetables or random wall clock.
#include "timing.h"
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { Hz = 48000, N = Hz * FilmSeconds };
static const double beat = 60.0 / BPM, tau = 6.283185307179586;
static float left[N], right[N], sendL[N], sendR[N];
static uint32_t state = Seed;
static inline double clip(double x) {
    return fmin(1, fmax(0, x));
}
static inline double noise(void) {
    state ^= state << 13;
    state ^= state >> 17;
    state ^= state << 5;
    return (double)state / 2147483648. - 1;
}
static inline double hz(double note) {
    return 440 * exp2((note - 69) / 12);
}
static inline double phase(double cycles) {
    return cycles - floor(cycles);
}
static inline double osc(double cycles) {
    return sin(tau * cycles);
}
static inline double tri(double cycles) {
    return 4 * fabs(phase(cycles) - .5) - 1;
}
static inline void voice(int i, double value, double pan, double echo) {
    if (i < 0 || i >= N) return;
    double l = value * (1 - pan), r = value * (1 + pan);
    left[i] += l;
    right[i] += r;
    sendL[i] += echo * l;
    sendR[i] += echo * r;
}
static void kick(double when, double gain) {
    int first = lround(when * Hz);
    for (int j = 0; j < Hz * .47; j++) {
        double t = j / (double)Hz;
        double pitch = 49 * t + 5.4 * (1 - exp(-t * 36)) + 1.0 * (1 - exp(-t * 280));
        double env = (1 - exp(-t * 1800)) * exp(-t * 9.1) * clip((.46 - t) * 15);
        double click = noise() * exp(-t * 590);
        double body = tanh(1.43 * osc(pitch) + .18 * osc(2 * pitch + .1));
        voice(first + j, gain * (.99 * body * env + .19 * click), 0, 0);
    }
}
static void snare(double when, double gain) {
    int start = lround(when * Hz);
    double lp = 0, hi = 0, lp2 = 0;
    for (int j = 0; j < Hz * .32; j++) {
        double t = j / (double)Hz, white = noise();
        lp += .38 * (white - lp);
        hi += .073 * (white - hi);
        lp2 += .24 * (noise() - lp2);
        double flicks =
            exp(-t * 135) + (t > .008 ? exp(-155 * (t - .008)) : 0) + (t > .017 ? exp(-135 * (t - .017)) : 0);
        double grit = (lp - hi) * (.74 * exp(-19 * t) + .54 * flicks);
        double body = osc(188 * t + .8 * (1 - exp(-60 * t))) * exp(-25 * t);
        double snap = (.33 * body + grit) * gain * clip(t * 1500);
        voice(start + j, snap, -.06, .12);
        voice(start + j + 185, lp2 * exp(-21 * t) * gain * .31, .53, .17);
    }
}
static void hat(double when, double strength, double length, double pan) {
    int start = lround(when * Hz);
    double low = 0;
    for (int j = 0; j < Hz * length * 6; j++) {
        double t = j / (double)Hz, raw = noise();
        low += .67 * (raw - low);
        double tick = (raw - low) + .14 * osc(7283 * t + .4 * osc(875 * t)) + .14 * osc(9310 * t);
        voice(start + j, strength * tick * exp(-t / length) * clip(t * 3300), pan, .08);
    }
}
static void bass(double when, int note, double len, double gain, double cutoff) {
    int first = lround(when * Hz);
    double freq = hz(note), a = 0, b = 0, c = 0;
    for (int j = 0; j < (len + .055) * Hz; j++) {
        double t = j / (double)Hz;
        double wobble = .13 * exp(-t * 40), f = freq * t + wobble;
        double sub = osc(f);
        double saw = 2 * phase(2 * f + .0022 * osc(2 * t)) - 1;
        double square = phase(2 * f + .018) < .43 ? 1 : -1;
        double env = clip(t * 380) * (.84 + .16 * exp(-12 * t)) * exp(-fmax(0, t - len) * 99);
        double lowpass = .048 + cutoff * (.10 + .47 * exp(-t * 28));
        a += lowpass * (saw + .36 * square - a);
        b += lowpass * (a - b);
        c += .033 * (b - c);
        double side = .17 + .83 * clip((fmod(when + t, beat) - .012) / .113);
        double value = tanh(1.14 * sub + .41 * tri(f + .25) + .85 * (b - c) + .18 * osc(3 * f));
        voice(first + j, gain * value * env * side, 0, 0);
    }
}
static void pluck(double when, double note, double strength, double pan, double tail) {
    int first = lround(when * Hz);
    double f = hz(note);
    for (int j = 0; j < Hz * tail * 7; j++) {
        double t = j / (double)Hz;
        double env = (1 - exp(-t * 500)) * exp(-t / tail);
        double fm = osc(f * t + .11 * osc(2.998 * f * t) * exp(-t * 16));
        double timbre = .56 * fm + .15 * tri(2 * f * t + .22) + .27 * osc(1.003 * f * t + .02) +
                        .08 * osc(4 * f * t) * exp(-t * 8);
        voice(first + j, timbre * env * strength, pan, .51);
    }
}
static void chord(double when, int root, double gain, double hold, int flavor) {
    static const int voicing[][4] = {{0, 7, 15, 26}, {0, 7, 16, 23}, {0, 7, 14, 19}};
    for (int k = 0; k < 4; k++) {
        int start = lround(when * Hz);
        double f = hz(root + voicing[flavor][k]), a = 0, b = 0;
        for (int j = 0; j < (hold + .65) * Hz; j++) {
            double t = j / (double)Hz;
            double v =
                tri(f * t + .41) + .55 * tri(1.005 * f * t + .23) + .66 * (phase(f * .996 * t + .52) * 2 - 1);
            double coef = .067 + .37 * exp(-t * 8);
            a += coef * (v - a);
            b += coef * (a - b);
            double env = clip(t * 80) * exp(-fmax(t - hold, 0) * 9) * (.65 + .35 * exp(-2 * t));
            double side = .49 + .51 * clip(fmod(when + t, beat) * 7);
            voice(start + j, gain * b * env * side, (k % 2 ? 1 : -1) * (.33 + .07 * k), .35);
        }
    }
}
static void impact(double when, double gain, double length) {
    int first = lround(when * Hz);
    double lo = 0, side = 0;
    for (int j = 0; j < Hz * length; j++) {
        double t = j / (double)Hz, r = t / length;
        double a = noise();
        lo += .084 * (a - lo);
        side += .054 * (noise() - side);
        double decay = exp(-6.9 * r) * clip(t * 1500);
        double boom = osc(41 * t + 2.55 * (1 - exp(-t * 49)));
        double crack = (a - lo) * exp(-t * 91);
        voice(first + j, gain * (.79 * boom + .73 * lo + .27 * crack) * decay, 0, .065);
        voice(first + j + 140, gain * side * 1.14 * exp(-4 * r) * clip(t * 600), .69, .38);
    }
}
static void ramp(double when, double length, double gain, int falling) {
    int first = lround(when * Hz);
    double filtered = 0;
    for (int j = 0; j < length * Hz; j++) {
        double t = j / (double)Hz, r = t / length, v = falling ? 1 - r : r;
        double k = .014 + .79 * v * v * v;
        filtered += k * (noise() - filtered);
        double pitch = falling ? 880 * t - 380 * t * r : 73 * t + 188 * t * r;
        double env = pow(r, 1.9) * clip((1 - r) * 46);
        voice(first + j, gain * env * (filtered + .26 * osc(pitch)), .55 * osc(.5 * r - .25), .15);
    }
}
static void tick(double when, double pitch, double gain, double pan) {
    int first = lround(when * Hz);
    for (int j = 0; j < Hz * .07; j++) {
        double t = j / (double)Hz;
        double v = .51 * osc(pitch * t) + .24 * osc(pitch * 1.698 * t) + .25 * noise();
        voice(first + j, gain * v * clip(t * 2200) * exp(-t * 97), pan, .24);
    }
}
static void arrange(void) {
    static const int roots[] = {29, 29, 25, 27, 29, 32, 25, 27, 29, 29, 32, 27, 25, 27, 29, 29, 29, 29};
    static const int arp[] = {12, 19, 24, 27, 19, 24, 31, 26, 12, 24, 19, 31, 26, 19, 15, 24};
    // Four-on-the-floor foundation, with one short break for the terminal.
    for (int i = 0; i < 68; i++) {
        double t = i * beat;
        int bar = i / 4, step = i % 4, root = roots[bar];
        int breakdown = (i >= 34 && i < 38), outro = i >= 60;
        if ((i != 1 && i < 60 && !breakdown) || i == 34 || i == 62) kick(t, i >= 4 ? .86 : .98);
        if (i % 2 && i > 3 && !outro && !breakdown) snare(t, .77);
        if (i >= 2 && i < 60) {
            hat(t + .5 * beat, breakdown ? .11 : .26, i % 4 == 3 ? .068 : .041, .31);
            if (!breakdown && i >= 4) {
                hat(t + .01, .10, .018, -.22);
                hat(t + .75 * beat, .115, .013, -.27);
                if (i % 2 == 1) hat(t + .25 * beat, .088, .012, .22);
            }
            if (i % 8 == 7)
                for (int k = 4; k < 8; k++)
                    hat(t + k * beat / 8., .075 + .013 * k, .012, .36 * (k % 2 ? 1 : -1));
        }
        if (i < 60 && !breakdown) {
            bass(t, root, beat * .41, .59, .56);
            bass(t + .505 * beat, root + (step == 3 ? 7 : 0), beat * (step == 3 ? .20 : .27), .53, .39);
            if (step != 1) bass(t + .768 * beat, root + (step == 2 ? 7 : 12), beat * .14, .38, .72);
        }
        if (step == 0 && i < 60 && !breakdown)
            chord(t, root + 12, .076, beat * 1.27, (bar == 2 || bar == 5 || bar == 6 || bar == 12) ? 1 : 0);
        if (i >= 12 && i < 59 && !breakdown) {
            double level = i > 32 && i < 48 ? .062 : .122;
            for (int k = 0; k < 4; k++) {
                int q = step * 4 + k;
                if ((bar % 2 || k % 2) && !(i >= 51 && k % 2 == 0))
                    pluck(t + k * beat * .25, root + 12 + arp[q], level * (k == 2 ? 1.19 : .76),
                          (q % 2 ? .40 : -.4), .072);
            }
        }
    }
    chord(0, 41, .127, .64, 0);
    ramp(.03, HookCuts[1] / (double)Rate - .04, .38, 1);
    impact(HookCuts[1] / (double)Rate, 1.02, 1.13);
    for (int i = 0; i < 44; i++) {
        double r = (noise() + 1) / 2;
        tick(.94 + .59 * r * r, 1100 + 1800 * (noise() + 1), .23 * (1 - r * .6), .86 * noise());
    }
    for (int i = 0; i < 6; i++) {
        double t = ManifestoCuts[i] / (double)Rate;
        impact(t, i % 2 ? .62 : .48, .34);
        tick(t, 490 + 107 * i, .27, .12 * noise());
        if (i % 2) snare(t, .39);
    }
    for (int i = 0; i < 46; i++) {
        double r = i / 46.;
        tick(5.85 + 2.46 * (1 - pow(1 - r, 1.32)), 870 + 1460 * r, .105 + .036 * r, .49 * osc(r * 1.52));
    }
    for (size_t i = 0; i < sizeof(CutFrames) / sizeof(*CutFrames); i++) {
        int f = CutFrames[i];
        if (f < 300 || f >= 1734) continue;
        double t = f / (double)Rate;
        int strong = f == 506 || f == 960 || f == 1350 || f == 1609;
        ramp(t - (strong ? .29 : .11), strong ? .29 : .11, strong ? .44 : .26, 0);
        impact(t, strong ? .83 : .44, strong ? .70 : .31);
    }
    for (int j = 0; j < 25; j++)
        tick(10.27 + .068 * j, 1130 + 52 * j, .066, .32 * noise());
    for (int j = 0; j < 13; j++)
        tick(12.95 + .19 * j, 1350 + 148 * (j % 3), .084, .18 * noise());
    for (int j = 0; j < 17; j++)
        tick(16.24 + .043 * j, 520 + 82 * noise(), .125, .16 * noise());
    for (int i = 0; i < 2; i++) {
        double t = 16 + (i ? 4.08 : 1.30) - DemoOffset / (double)Rate;
        tick(t, 930, .31, -.1);
        tick(t + .039, 686, .19, .1);
    }
    ramp(28.02, .86, .49, 1);
    impact(28.9, .94, .98);
    bass(28.9, 29, 1.20, .64, .32);
    chord(28.9, 41, .18, 2.38, 0);
    pluck(29.38, 72, .25, -.28, .45);
    pluck(29.85, 79, .16, .30, .31);
    pluck(30.32, 77, .18, .12, .43);
    impact(31.39, .47, .54);
}
static void u16(FILE *f, uint16_t v) {
    fputc(v & 255, f);
    fputc(v >> 8, f);
}
static void u32(FILE *f, uint32_t v) {
    u16(f, v);
    u16(f, v >> 16);
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    arrange();
    int delay = lround(.75 * beat * Hz);
    double dl = 0, dr = 0, oldL = 0, oldR = 0, hpL = 0, hpR = 0;
    double peak = 0, sum = 0;
    for (int i = 0; i < N; i++) {
        if (i > delay) {
            dl += .31 * (sendR[i - delay] - dl);
            dr += .31 * (sendL[i - delay] - dr);
            sendL[i] += .45 * dl;
            sendR[i] += .45 * dr;
        }
        double l = left[i] + .64 * dl, r = right[i] + .64 * dr;
        hpL = l - oldL + .9977 * hpL;
        hpR = r - oldR + .9977 * hpR;
        oldL = l;
        oldR = r;
        double fade = clip(i / 55.) * clip((N - 1 - i) / 4800.);
        left[i] = tanh(hpL * 1.03) * fade;
        right[i] = tanh(hpR * 1.03) * fade;
        peak = fmax(peak, fmax(fabs(left[i]), fabs(right[i])));
        sum += left[i] * left[i] + right[i] * right[i];
    }
    double gain = .829 / peak;
    FILE *f = fopen(argv[1], "wb");
    if (!f) return 3;
    fwrite("RIFF", 1, 4, f);
    u32(f, 36 + N * 4);
    fwrite("WAVEfmt ", 1, 8, f);
    u32(f, 16);
    u16(f, 1);
    u16(f, 2);
    u32(f, Hz);
    u32(f, Hz * 4);
    u16(f, 4);
    u16(f, 16);
    fwrite("data", 1, 4, f);
    u32(f, N * 4);
    for (int i = 0; i < N; i++) {
        u16(f, (int16_t)lround(left[i] * gain * 32767));
        u16(f, (int16_t)lround(right[i] * gain * 32767));
    }
    printf("Score • %d bpm, %d Hz stereo, %.2f dBFS peak, %.2f dBFS RMS\n", BPM, Hz, 20 * log10(peak * gain),
           10 * log10(sum / (N * 2) * gain * gain));
    return fclose(f) != 0;
}
