#pragma once
#include <math.h>

typedef struct {
    double value, velocity;
} Spring;

// Closed form of x'' + 2ωx' + ω²(x-target) = 0. Preserve velocity when
// retargeting. The response is stable at arbitrary output frame rates.
static inline double Step(Spring *s, double target, double omega, double dt) {
    double d = s->value - target, b = s->velocity + omega * d, e = exp(-omega * dt);
    s->value = target + (d + b * dt) * e;
    s->velocity = (s->velocity - omega * b * dt) * e;
    return s->value;
}

static inline double Framing(double pos) {
    // At an edge, pin that edge. In the middle, give the click some lead room.
    double t = fmin(1.0, fmax(0.0, (pos - .12) / .76));
    return t * t * (3 - 2 * t);
}

static inline double VerticalFraming(double pos) {
    double edge = fmin(pos, 1 - pos);
    double t = fmin(1.0, fmax(0.0, (edge - .17) / .14));
    double u = edge * t * t * (3 - 2 * t);
    return pos < .5 ? u : 1 - u;
}
