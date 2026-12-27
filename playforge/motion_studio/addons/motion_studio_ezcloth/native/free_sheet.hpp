#pragma once

#include "surface.hpp"
#include <utility>

namespace ez {

// Pack opposite vertices of each fold with the edge constraints at setup.
// Both the free sheet and animated surfaces use this solver path.
inline bool pack_fold_links(Solver &sim, float stiffness) {
    for (const Bend &q : sim.bend) {
        int a = q.ids[0], b = q.ids[1];
        if (a > b) std::swap(a, b);
        const float rest = length(sim.current[a] - sim.current[b]);
        if (!(rest > 1.e-6f)) return false;
        sim.standard.push_back({a, b, rest, stiffness});
    }
    sim.bend.clear();
    return true;
}

inline void project_tethers(Solver &sim, const std::vector<Link> &tethers) {
    for (int pass=0;pass<sim.stretch_iterations;++pass) {
        for (const Link &link : tethers) {
            const Vec d = sim.current[link.b] - sim.current[link.a];
            const float sq = dot(d, d);
            if (sq > link.rest * link.rest)
                sim.current[link.b] += d * ((link.rest / std::sqrt(sq) - 1.f) * link.stiffness);
        }
    }
}

// A single, initially flat sheet with stationary pins. All solver inputs are
// centimetres, seconds and inverse masses. No animated targets or colliders.
// Keep the character solver's bend stencil and skin-relative limits separate.
class FreeSheet {
    Solver sim;
    std::vector<Link> tethers;

public:
    bool configure(const std::vector<Vec> &positions, const std::vector<float> &inverse_mass,
                   const int32_t *indices, int count) {
        if (!indices || count <= 0 || count % 3 || positions.empty() ||
            positions.size() != inverse_mass.size() || positions.size() > 65535) return false;
        bool pinned = false, movable = false;
        for (size_t i = 0; i < positions.size(); ++i) {
            const auto &v = positions[i];
            const float w = inverse_mass[i];
            if (!std::isfinite(dot(v, v)) || !std::isfinite(w) || w < 0) return false;
            pinned |= w == 0;
            movable |= w > 0;
        }
        if (!pinned || !movable) return false;
        Surface sheet;
        sheet.slack = 0;
        sheet.sim.current = positions;
        sheet.sim.inv_mass = inverse_mass;
        if (!sheet.topology(indices, count, 1.f, 1.f, 1.f)) return false;

        if (!pack_fold_links(sheet.sim, 1.f)) return false;
        tethers.clear();
        tethers.swap(sheet.sim.stretch);
        sim = std::move(sheet.sim);
        sim.prepare(0, 0);
        return true;
    }

    void step(float dt, Vec gravity, int width = 8) {
        if (sim.current.empty() || !(dt > 0) || !std::isfinite(dt) ||
            !std::isfinite(dot(gravity, gravity))) return;
        // One Verlet integration, two constraint iterations. Enforce a
        // one-sided tether after each pass without pulling the sheet to rest.
        sim.step(dt, gravity, 0, {}, 1, width);
        project_tethers(sim, tethers);
        sim.solve_standard(width, 1);
        project_tethers(sim, tethers);
    }

    const std::vector<Vec> &positions() const { return sim.current; }
};

} // namespace ez
