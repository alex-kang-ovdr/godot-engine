#pragma once

// Dependency-free convex k-DOP construction and sphere contact projection.
// Plane convention: dot(plane.normal, p) <= plane.offset is inside.
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <vector>

namespace ez::hull {

struct Vec3 {
    float x = 0.f, y = 0.f, z = 0.f;
};

inline Vec3 operator+(Vec3 a, Vec3 b) { return {a.x+b.x, a.y+b.y, a.z+b.z}; }
inline Vec3 operator-(Vec3 a, Vec3 b) { return {a.x-b.x, a.y-b.y, a.z-b.z}; }
inline Vec3 operator*(Vec3 a, float s) { return {a.x*s, a.y*s, a.z*s}; }
inline Vec3 operator/(Vec3 a, float s) { return {a.x/s, a.y/s, a.z/s}; }
inline float dot(Vec3 a, Vec3 b) { return a.x*b.x + a.y*b.y + a.z*b.z; }
inline float length_sq(Vec3 a) { return dot(a, a); }

struct Aabb { Vec3 min{}, max{}; };
struct Plane { Vec3 normal{}; float offset = 0.f; };
enum class Kind { Kd16 = 16, Kd32 = 32, Kd64 = 64 };

struct Hull {
    Kind kind = Kind::Kd16;
    std::vector<Plane> planes;
    Aabb bounds{};
    Vec3 center{};
    float radius = 0.f;

    bool build(const std::vector<Vec3>& points, Kind requested = Kind::Kd16);
};

struct Stats {
    std::size_t hull_tests = 0;
    std::size_t plane_tests = 0;
    std::size_t contacts = 0;
    float total_depth = 0.f;
    float max_depth = 0.f;
};

namespace detail {
inline float length(Vec3 v) { return std::sqrt(length_sq(v)); }
inline Vec3 normalized(Vec3 v) { const float n = length(v); return n > 1e-12f ? v/n : Vec3{}; }
inline Vec3 cross(Vec3 a, Vec3 b) {
    return {a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x};
}
inline bool finite(Vec3 p) {
    return std::isfinite(p.x) && std::isfinite(p.y) && std::isfinite(p.z);
}

// Generate an antipodal, deterministic set of directions. Integer lattice
// directions keep the implementation small and ensure the requested plane
// counts are exact (8, 16, or 32 normal pairs).
inline std::vector<Vec3> directions(int count) {
    struct Candidate { Vec3 v; int norm; };
    std::vector<Candidate> c;
    for (int x=-5; x<=5; ++x) for (int y=-5; y<=5; ++y) for (int z=-5; z<=5; ++z) {
        if (x==0 && y==0 && z==0) continue;
        // Keep one representative from each antipodal pair.
        if (x < 0 || (x==0 && y < 0) || (x==0 && y==0 && z < 0)) continue;
        c.push_back({{float(x),float(y),float(z)}, x*x+y*y+z*z});
    }
    std::sort(c.begin(), c.end(), [](const Candidate& a, const Candidate& b) {
        if (a.norm != b.norm) return a.norm < b.norm;
        if (a.v.x != b.v.x) return a.v.x < b.v.x;
        if (a.v.y != b.v.y) return a.v.y < b.v.y;
        return a.v.z < b.v.z;
    });
    std::vector<Vec3> out;
    out.reserve(count);
    for (const auto& item : c) {
        const Vec3 n = normalized(item.v);
        bool duplicate = false;
        for (Vec3 old : out) if (dot(n, old) > 0.99999f) { duplicate = true; break; }
        if (!duplicate) out.push_back(n);
        if (int(out.size()) == count) break;
    }
    return out;
}
} // namespace detail

inline bool Hull::build(const std::vector<Vec3>& points, Kind requested) {
    const int planes_count = int(requested);
    if (points.empty() || (planes_count != 16 && planes_count != 32 && planes_count != 64)) {
        planes.clear();
        return false;
    }
    bounds.min = bounds.max = points.front();
    center = {};
    for (Vec3 p : points) {
        if (!detail::finite(p)) { planes.clear(); return false; }
        bounds.min = {std::min(bounds.min.x,p.x), std::min(bounds.min.y,p.y), std::min(bounds.min.z,p.z)};
        bounds.max = {std::max(bounds.max.x,p.x), std::max(bounds.max.y,p.y), std::max(bounds.max.z,p.z)};
        center = center + p;
    }
    center = center / float(points.size());
    radius = 0.f;
    for (Vec3 p : points) radius = std::max(radius, detail::length(p-center));
    planes.clear();
    planes.reserve(std::size_t(planes_count));
    for (Vec3 n : detail::directions(planes_count/2)) {
        float lo = dot(n, points.front()), hi = lo;
        for (Vec3 p : points) { const float d = dot(n,p); lo=std::min(lo,d); hi=std::max(hi,d); }
        planes.push_back({n,hi});
        planes.push_back({n * -1.f,-lo});
    }
    kind = requested;
    return int(planes.size()) == planes_count;
}

// Project a sphere center against a convex k-DOP. `previous` chooses the
// entering face when the center crossed into the hull; friction damps the
// tangential part of its frame displacement after contact correction.
inline bool project_sphere(Vec3& position, Vec3 previous, float sphere_radius,
                           const Hull& hull, float friction = 0.f, Stats* stats = nullptr) {
    if (stats) ++stats->hull_tests;
    if (hull.planes.empty() || !detail::finite(position) || !detail::finite(previous) ||
        !std::isfinite(sphere_radius) || sphere_radius < 0.f) return false;
    const auto &lo=hull.bounds.min, &hi=hull.bounds.max;
    if (position.x<lo.x-sphere_radius || position.x>hi.x+sphere_radius ||
        position.y<lo.y-sphere_radius || position.y>hi.y+sphere_radius ||
        position.z<lo.z-sphere_radius || position.z>hi.z+sphere_radius) return false;
    float max_distance = -INFINITY;
    int nearest = -1;
    float nearest_distance = -INFINITY;
    float prior_best = 0.f;
    int entry_plane = -1;
    for (std::size_t i=0; i<hull.planes.size(); ++i) {
        const Plane& p = hull.planes[i];
        const float d = dot(p.normal, position) - p.offset;
        if (stats) ++stats->plane_tests;
        if (d >= sphere_radius) return false;
        if (d > max_distance) max_distance = d;
        // Among interior faces, largest signed distance is the closest face.
        if (d > nearest_distance) { nearest_distance = d; nearest = int(i); }
        const float old_d = dot(p.normal, previous) - p.offset;
        if (old_d > prior_best) { prior_best = old_d; entry_plane = int(i); }
    }
    if (max_distance >= sphere_radius) return false;
    const bool center_inside = max_distance <= 0.f;
    int selected = nearest;
    float depth = 0.f;
    if (center_inside) {
        if (entry_plane >= 0) selected = entry_plane;
        const float signed_distance = dot(hull.planes[selected].normal, position) - hull.planes[selected].offset;
        depth = sphere_radius - signed_distance;
    } else {
        // Outside the hull, max_distance is the separating-plane distance.
        selected = nearest;
        depth = sphere_radius - max_distance;
    }
    if (selected < 0 || depth <= 0.f) return false;
    const Vec3 normal = hull.planes[selected].normal;
    position = position + normal * depth;
    const float mu = std::max(0.f, std::min(1.f, friction));
    if (mu > 0.f) {
        const Vec3 displacement = position - previous;
        const Vec3 tangent = displacement - normal * dot(displacement, normal);
        position = position - tangent * mu;
    }
    if (stats) {
        ++stats->contacts;
        stats->total_depth += depth;
        stats->max_depth = std::max(stats->max_depth, depth);
    }
    return true;
}

} // namespace ez::hull
