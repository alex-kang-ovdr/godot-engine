#pragma once
#include "solver.hpp"

namespace ez {

// A profile has one particle radius. Transpose movable positions once
// per step and do the same padded FContactBounds test four at a time.
class ContactCandidates {
    using Packet = btClothSimd::FVector3x4;
    std::vector<Packet> positions;
    std::vector<int> candidates, touched;

public:
    template<class Solve>
    void visit(const std::vector<int> &ids, const std::vector<Vec> &current, float radius,
               const std::vector<Capsule> &shapes, float band, Solve solve) {
        using namespace btClothSimd;
        const int count = int(ids.size()), packets = count / 4;
        const auto reach = VectorSetFloat1(std::max(0.f, radius));
        positions.resize(packets);
        candidates.reserve(count);
        touched.reserve(packets);
        auto refresh = [&](int b) { positions[b] = Packet::Gather(ids.data() + 4*b, current.data()); };
        for (int b = 0; b < packets; ++b) refresh(b);
        for (int j = 0; j < int(shapes.size()); ++j) {
            const auto &c = shapes[j];
            const btCloth::FContactBounds box(c.a, c.b, std::max(c.ra, c.rb) + band);
            float lo[4], hi[4];
            VectorStore(box.Min, lo);
            VectorStore(box.Max, hi);
            const auto low = Packet::Broadcast(lo), high = Packet::Broadcast(hi);
            candidates.clear();
            touched.clear();
            for (int b = 0; b < packets; ++b) {
                auto gap = [&](int k) {
                    return btCloth::FContactBounds::Outside(low[k], high[k], positions[b][k]);
                };
                const auto outside = VectorMax(gap(0), VectorMax(gap(1), gap(2)));
                int mask = 15 ^ VectorMaskBits(VectorCompareGT(outside, reach));
                if (!mask) continue;
                touched.push_back(b);
                // Visit set bits in order to preserve the solver's SIMD groups.
                static constexpr int first[16] = {0,0,1,0,2,0,1,0,3,0,1,0,2,0,1,0};
                for (; mask; mask &= mask - 1) candidates.push_back(ids[b*4 + first[mask]]);
            }
            for (int k = 4*packets; k < count; ++k)
                if (!box.Reject(current[ids[k]], radius)) candidates.push_back(ids[k]);
            if (candidates.empty()) continue;
            solve(j, candidates);
            // Contact can push a vertex into the next capsule. The scalar
            // tail reads live positions, only the touched packets need a reload.
            for (int b : touched) refresh(b);
        }
    }
};
} // namespace ez
