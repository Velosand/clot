#include "../src/motion.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    for (int fps = 1; fps <= 60; fps++) {
        Spring z = {1, 0}, pan = {0, 0};
        double last = z.value;
        for (int i = 0; i < fps; i++) {
            double next = Step(&z, 1.46, 10.6, 1. / fps);
            assert(next >= last - 1e-12 && next <= 1.46 + 1e-12);
            last = next;
        }
        // The exact spring reaches the same position at one second regardless of cadence.
        assert(fabs(z.value - (1.46 - .46 * 11.6 * exp(-10.6))) < 1e-10);
        for (int i = 0; i < fps * 3; i++) {
            double push = i < fps * 2 ? .46 : 0;
            Step(&z, 1 + push, 10.6, 1. / fps);
            Step(&pan, (i % 7 < 3) ? push : 0, 10.6, 1. / fps);
            assert(pan.value >= -1e-9 && pan.value <= z.value - 1 + 1e-9);
        }
        assert(fabs(z.value - 1) < .001);
    }
    for (int i = 0; i <= 100; i++) {
        double p = i / 100.;
        assert(Framing(p) >= 0 && Framing(p) <= 1 && VerticalFraming(p) >= 0 && VerticalFraming(p) <= 1);
        assert(fabs(Framing(p) + Framing(1 - p) - 1) < 1e-9);
        assert(fabs(VerticalFraming(p) + VerticalFraming(1 - p) - 1) < 1e-9);
    }
    puts("ok • spring response, retargeting and edge framing at 1–60 fps");
}
