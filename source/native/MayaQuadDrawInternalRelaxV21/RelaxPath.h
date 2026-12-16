#pragma once
#include <algorithm>
#include <cmath>

namespace mqd_relax {

// All distances here are logical viewport pixels, not world units or device pixels.
// Carry fractional travel across OS messages. Doubling the event rate should
// not double the amount of smoothing or create an extra dab at every turn.
class Path {
    double x_ = 0, y_ = 0, carry_ = 0;
    bool started_ = false;
public:
    template<class Dab>
    void feed(double x, double y, double radius, Dab dab) {
        if (!std::isfinite(x) || !std::isfinite(y) || !(radius > 0)) return;
        const double spacing = std::clamp(radius * 0.16, 0.75, 6.0);
        if (!started_) {
            started_ = true;
            dab(x, y, spacing / radius);
        } else {
            const double dx = x - x_, dy = y - y_;
            const double distance = std::hypot(dx, dy);
            if (distance == 0) return;
            const double total = carry_ + distance;
            const auto count = static_cast<int>(std::floor(total / spacing + 1.e-9));
            for (int i = 1; i <= count; ++i) {
                const double t = std::min(1.0, (i * spacing - carry_) / distance);
                dab(x_ + t * dx, y_ + t * dy, spacing / radius);
            }
            carry_ = std::max(0., total - count * spacing);
        }
        x_ = x;
        y_ = y;
    }
};

inline float weight(float normalizedDistance, float focus) {
    if (!(normalizedDistance < 1.f)) return 0.f;
    if (normalizedDistance <= focus) return 1.f;
    const float q = (1.f - normalizedDistance) / (1.f - focus);
    return q * q * (3.f - 2.f * q);
}

inline float blend(float weight, float strength, float stepOverRadius) {
    // Two moderate passes' worth of relaxation across a brush diameter.
    // Each substep stays under 0.5 even at full strength on a tiny brush.
    return std::min(0.44f, -std::expm1(-1.55f * weight * strength * stepOverRadius));
}
}
