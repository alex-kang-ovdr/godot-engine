#pragma once

// Included inside namespace ez after Vec and dot in solver.hpp.
class SoftVolume {
    using Face = std::array<int, 3>;
    struct Patch {
        std::vector<int> vertices;
        // Back vertices use the bitwise complement of the front particle id.
        std::vector<Face> faces;
        int front_count = 0;
        double rest6 = 0;
        float limit = 0;
        bool open() const { return int(faces.size()) > front_count; }
    };
    std::vector<Patch> patches;
    std::vector<Vec> back, gradient;
    float depth = 0, error = 0;

    static Vec cross(Vec a, Vec b) {
        return {a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x};
    }

    // Reconstruct the kinematic backing in the animated pose, including rotation.
    bool update_back(const Patch &p, const std::vector<Vec> &target) {
        if (target.size() != back.size()) return false;
        for (int i : p.vertices) back[i] = {};
        for (int j = 0; j < p.front_count; ++j) {
            const Face &f = p.faces[j];
            Vec n = cross(target[f[1]]-target[f[0]], target[f[2]]-target[f[0]]);
            for (int i : f) back[i] += n;
        }
        for (int i : p.vertices) {
            float n2 = dot(back[i], back[i]);
            if (!(n2 > 0) || !std::isfinite(n2)) return false;
            back[i] = target[i] - back[i] * (depth / std::sqrt(n2));
        }
        return true;
    }

    // Signed volume and its derivatives both omit the factor 1/6.
    double measure(const Patch &p, const std::vector<Vec> &x) {
        for (int i : p.vertices) gradient[i] = {};
        Vec origin = x[p.vertices.front()];
        auto local = [&](int i) { return (i < 0 ? back[~i] : x[i]) - origin; };
        double v = 0;
        for (const Face &f : p.faces) {
            Vec a = local(f[0]), b = local(f[1]), c = local(f[2]);
            Vec bc = cross(b,c);
            v += dot(a,bc);
            if (f[0] >= 0) gradient[f[0]] += bc;
            if (f[1] >= 0) gradient[f[1]] += cross(c,a);
            if (f[2] >= 0) gradient[f[2]] += cross(a,b);
        }
        return v;
    }

public:
    void clear() { patches.clear(); gradient.clear(); back.clear(); error = 0; }
    int count() const { return int(patches.size()); }
    float max_error() const { return error; }

    // A rigid output correction moves the entire region, including its pins.
    // Do not feed this translation into the next step's velocity or rest pose.
    bool claim_region(int id, std::vector<int> &owners) const {
        if (id < 0 || id >= count() || owners.size() != gradient.size()) return false;
        for (int i : patches[id].vertices) {
            if (owners[i] != -1) return false;
            owners[i] = id;
        }
        return true;
    }

    template<class V>
    V separate(V *points, int a, int b, V axis, float gap, const uint8_t *anchors=nullptr) const {
        auto project = [&](V v) { return v.x*axis.x + v.y*axis.y + v.z*axis.z; };
        const float n2 = project(axis);
        if (!points || a < 0 || b < 0 || a == b || a >= count() || b >= count() ||
            !(n2 > 1.e-14f) || !std::isfinite(n2) || !std::isfinite(gap) || gap < 0) return {};
        axis = axis * (1.f / std::sqrt(n2));
        const auto &first = patches[a].vertices;
        const auto &second = patches[b].vertices;
        // A shared seam belongs to both regions and must not create a gap.
        float lo = std::numeric_limits<float>::max(), hi = -lo;
        for (int i : first) if (!anchors || !anchors[i]) lo = std::min(lo, project(points[i]));
        for (int i : second) if (!anchors || !anchors[i]) hi = std::max(hi, project(points[i]));
        const float overlap = hi + gap - lo;
        if (!(overlap > 0)) return {};
        V shift = axis * (0.5f * overlap);
        for (int i : first) if (!anchors || !anchors[i]) points[i] += shift;
        for (int i : second) if (!anchors || !anchors[i]) points[i] -= shift;
        return shift;
    }

    bool build(const std::vector<Vec> &rest, const std::vector<int32_t> &indices,
               float back_depth, bool allow_back = true) {
        clear();
        if (indices.empty() || indices.size()%3) return false;
        depth = back_depth;
        struct Edge { int lo, hi, face, side; };
        std::vector<Edge> edges;
        std::vector<Face> faces;
        for (size_t k = 0; k < indices.size(); k += 3) {
            Face f{indices[k], indices[k+1], indices[k+2]};
            for (int i : f) if (i < 0 || size_t(i) >= rest.size()) return false;
            Vec n = cross(rest[f[1]]-rest[f[0]], rest[f[2]]-rest[f[0]]);
            if (!(dot(n,n) > 0) || !std::isfinite(dot(n,n))) return false;
            for (int s = 0; s < 3; ++s) {
                int a = f[s], b = f[(s+1)%3];
                edges.push_back({std::min(a,b), std::max(a,b), int(faces.size()), s});
            }
            faces.push_back(f);
        }
        std::sort(edges.begin(), edges.end(), [](const Edge &a, const Edge &b) {
            return a.lo == b.lo ? a.hi < b.hi : a.lo < b.lo;
        });
        // Opposite edge directions preserve winding, equal directions require a flip.
        std::vector<Face> adjacent(faces.size(), Face{-1,-1,-1});
        std::vector<std::array<bool,3>> flip(faces.size());
        for (size_t i = 0; i < edges.size();) {
            const Edge &a = edges[i++];
            auto same = [&] { return i < edges.size() && edges[i].lo == a.lo && edges[i].hi == a.hi; };
            if (!same()) continue;
            const Edge &b = edges[i++];
            if (same()) return false; // Non-manifold edge.
            adjacent[a.face][a.side] = b.face;
            adjacent[b.face][b.side] = a.face;
            flip[a.face][a.side] = flip[b.face][b.side] = faces[a.face][a.side] == faces[b.face][b.side];
        }

        gradient.resize(rest.size());
        std::vector<int> winding(faces.size()), seen(rest.size(), -1);
        std::vector<int> queue;
        for (int seed = 0; seed < int(faces.size()); ++seed) {
            if (winding[seed]) continue;
            Patch p;
            std::vector<Face> walls;
            winding[seed] = 1;
            queue.assign(1, seed);
            double edge_sum = 0;
            bool valid = true;
            for (size_t k = 0; k < queue.size(); ++k) {
                int j = queue[k];
                Face f = faces[j];
                for (int s = 0; s < 3; ++s) {
                    int a = f[s], b = f[(s+1)%3];
                    if (seen[a] != seed) { seen[a] = seed; p.vertices.push_back(a); }
                    Vec d = rest[a]-rest[b];
                    edge_sum += std::sqrt(dot(d,d));
                    int other = adjacent[j][s];
                    if (other < 0) {
                        if (winding[j] < 0) std::swap(a,b);
                        walls.push_back({b,a,~a});
                        walls.push_back({b,~a,~b});
                    } else {
                        int sign = flip[j][s] ? -winding[j] : winding[j];
                        if (!winding[other]) { winding[other] = sign; queue.push_back(other); }
                        else if (winding[other] != sign) valid = false;
                    }
                }
                if (winding[j] < 0) std::swap(f[1],f[2]);
                p.faces.push_back(f);
            }
            if (!valid) continue;
            p.front_count = int(p.faces.size());
            p.limit = float(edge_sum / (12.0 * p.front_count));
            if (!walls.empty()) {
                if (!allow_back || !(depth > 0) || !std::isfinite(depth)) continue;
                back.resize(rest.size());
                for (int j = 0; j < p.front_count; ++j) {
                    Face f = p.faces[j];
                    p.faces.push_back({~f[0],~f[2],~f[1]});
                }
                p.faces.insert(p.faces.end(), walls.begin(), walls.end());
                if (!update_back(p, rest)) continue;
            }
            p.rest6 = measure(p, rest);
            if (std::isfinite(p.rest6) && std::abs(p.rest6) > 1.e-9 * p.limit * p.limit * p.limit)
                patches.push_back(std::move(p));
        }
        return !patches.empty();
    }

    void solve(std::vector<Vec> &current, const std::vector<Vec> &targets,
               const std::vector<float> &inv_mass, float stiffness) {
        error = 0;
        if (!(stiffness > 0) || !std::isfinite(stiffness) ||
            current.size() != gradient.size() || inv_mass.size() != current.size()) return;
        for (const Patch &p : patches) {
            if (p.open() && !update_back(p, targets)) continue;
            double delta = p.rest6 - measure(p,current);
            float relative = float(std::abs(delta / p.rest6));
            if (!std::isfinite(relative)) continue;
            error = std::max(error, relative);
            double denom = 0, peak = 0;
            for (int i : p.vertices) {
                double w = inv_mass[i];
                if (!(w > 0) || !std::isfinite(w)) continue;
                double g2 = dot(gradient[i],gradient[i]);
                denom += w*g2;
                peak = std::max(peak, w*w*g2);
            }
            if (!(denom > 0) || !std::isfinite(denom)) continue;
            // Bound the largest correction, preserving all relative mass ratios.
            double bound = p.limit / std::sqrt(peak);
            double lambda = std::clamp(delta * std::min(stiffness,1.f) / denom, -bound, bound);
            for (int i : p.vertices) {
                if (!(inv_mass[i] > 0) || !std::isfinite(inv_mass[i])) continue;
                double scale = lambda * inv_mass[i];
                for (int k = 0; k < 3; ++k) current[i][k] += float(gradient[i][k] * scale);
            }
        }
    }
};
