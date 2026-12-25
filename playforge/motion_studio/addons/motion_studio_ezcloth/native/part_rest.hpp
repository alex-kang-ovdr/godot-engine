#pragma once
#include "surface.hpp"
#include <cstring>

namespace ez {

// Each ribbon or panel owns a solver. Skip only an exact fixed point of
// its packed substeps and projection, never the input/anchor update.
class PartRest {
    std::vector<Vec> positions, targets;
    Vec force{};
    float step = 0;
    bool candidate = false, fixed = false;

    static bool same(const std::vector<Vec> &a, const std::vector<Vec> &b) {
        return a.size() == b.size() && (a.empty() ||
            std::memcmp(a.data(), b.data(), a.size() * sizeof(Vec)) == 0);
    }
public:
    bool sleeping = false;

    void wake() { sleeping = candidate = fixed = false; }

    bool begin(const Surface &c, const std::vector<Capsule> &last,
               const std::vector<Capsule> &shapes, Vec acceleration, float dt) {
        const auto &sim = c.sim;
        // A moving capsule affects interpolation even if it has just stopped.
        if (!same(sim.current, sim.previous) || shapes.size() != last.size()) {
            wake();
            return false;
        }
        for (size_t i = 0; i < shapes.size(); ++i) {
            const auto &a = shapes[i], &b = last[i];
            if (a.ra != b.ra || a.rb != b.rb || std::memcmp(&a.a, &b.a, sizeof(Vec)) ||
                    std::memcmp(&a.b, &b.b, sizeof(Vec))) {
                wake();
                return false;
            }
        }
        if (fixed && dt == step && !std::memcmp(&force, &acceleration, sizeof(Vec)) &&
                same(sim.current, positions) && same(c.targets, targets)) {
            sleeping = true;
            return true;
        }
        wake();
        candidate = true;
        positions = sim.current;
        targets = c.targets;
        force = acceleration;
        step = dt;
        return false;
    }

    void finish(const Surface &c) {
        fixed = candidate && same(c.sim.current, positions) && same(c.sim.previous, positions);
        candidate = false;
    }
};
} // namespace ez
