#include "../surface_projection.hpp"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>

using namespace ez;

static void equal(Vec a, Vec b, const char *field, int w, int h, int frame, int vertex) {
    for (int k = 0; k < 3; ++k) {
        if (!std::isfinite(a[k]) || std::memcmp(&a[k], &b[k], sizeof(float)) != 0) {
            std::fprintf(stderr, "%dx%d frame=%d vertex=%d %s[%d] reference=%a actual=%a\n",
                         w, h, frame, vertex, field, k, a[k], b[k]);
            std::exit(1);
        }
    }
}

static void exercise(SurfaceProjection &projection, int w, int h, unsigned seed, bool mixed = false) {
    std::mt19937 rng(seed);
    auto noise = [&]() { return (int(rng() % 2049) - 1024) / 1024.f; };
    Surface ref;
    ref.radius = .5f;
    ref.slack = seed % 2 ? .04f : 0.f;
    std::vector<int32_t> triangles;
    for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
        int i = y*w+x;
        bool pinned = mixed ? (i != w && i % 7 == 0) : (!y || (i != w && rng() % 5 == 0));
        ref.sim.current.push_back({2.f*x, 2.f*y, 0});
        ref.sim.inv_mass.push_back(pinned ? 0.f : (.75f + .25f*noise()));
        ref.weights.push_back(pinned ? 0.f : 1.f);
        ref.travel.push_back(pinned ? 0.f : (i == w ? 1.5f : 2.f + 1.875f*noise()));
        if (!mixed && x+1 < w && y+1 < h)
            triangles.insert(triangles.end(), {i,i+1,i+w,i+1,i+w+1,i+w});
    }
    if (mixed) {
        // Interleave a fan around moving vertex w, a strip and independent
        // quads. Reordering adjacent edges changes the Gauss-Seidel result.
        for (int x = 0; x+1 < w; ++x) {
            int a = 2*w+x, b = 4*w+x;
            triangles.insert(triangles.end(), {w,x,x+1, a,a+1,a+w, a+1,a+w+1,a+w});
            if (x % 2 == 0)
                triangles.insert(triangles.end(), {b,b+1,b+w, b+1,b+w+1,b+w});
        }
    }
    if (!ref.topology(triangles.data(), int(triangles.size()), 1.f, 1.f, 1.f)) std::abort();
    ref.sim.prepare(ref.radius, .2f);
    const auto rest = ref.sim.current;
    Surface got = ref;
    projection.prepare(got);
    for (int frame = 0; frame < 64; ++frame) {
        for (int i = 0; i < w*h; ++i) {
            Vec target = rest[i];
            if (frame >= 8)
                target += Vec{frame*.0625f + noise()*.25f, noise()*.5f, noise()};
            Vec v = ref.sim.current[i] - ref.sim.previous[i];
            Vec p = target;
            if (ref.sim.inv_mass[i]) {
                if (frame >= 8) p = ref.sim.current[i] + v*.65f + Vec{noise(), noise(), noise()};
                else if (frame) p.z = i == w ? ref.travel[i] : 3.f*noise();
            }
            ref.targets[i] = got.targets[i] = target;
            ref.sim.previous[i] = got.sim.previous[i] = ref.sim.current[i];
            ref.sim.current[i] = got.sim.current[i] = p;
        }
        auto c = ref.targets[w]; // Always mobile; boundary at radius + travel + 1 = 3 cm.
        const Vec axis{0,0,2};
        std::vector<Capsule> shapes;
        if (frame % 8 != 0) {
            shapes.push_back({c,c,1,1,{}});
            shapes.push_back({c-axis,c+axis,1,1,{}});
            shapes.push_back({c-axis,c+axis,.2f,2,{}});
            shapes.push_back({c+axis,c-axis,2,.2f,{}});
            shapes.push_back({c,c+axis,4,.5f,{}}); // Enclosed end sphere.
            shapes.push_back({c,c,0,2,{}});
            shapes.push_back({{200,0,0},{220,0,0},.5f,1,{}}); // Fully rejected.
            for (float z : {std::nextafter(3.f,0.f), 3.f, std::nextafter(3.f,4.f)}) {
                Vec point = c + Vec{0,0,z};
                shapes.push_back({point,point,1,1,{}});
            }
        }
        if (frame >= 8 && frame % 3) {
            for (int j = 0; j < frame % 11; ++j) {
                Vec a = ref.targets[rng() % (w*h)], b = ref.targets[rng() % (w*h)];
                shapes.push_back({a,b,2.f+noise(),2.f+noise(),{}});
            }
        }
        bool stretch = (frame % 4 < 2) != bool((frame / 8) % 2);
        ref.project(shapes, stretch);
        projection.project(got, shapes, stretch);
        for (int i = 0; i < w*h; ++i) {
            equal(ref.sim.current[i], got.sim.current[i], "position", w,h,frame,i);
            equal(ref.sim.previous[i], got.sim.previous[i], "previous", w,h,frame,i);
            equal(ref.sim.current[i]-ref.sim.previous[i], got.sim.current[i]-got.sim.previous[i],
                  "velocity", w,h,frame,i);
        }
    }
}

int main() {
    SurfaceProjection projection;
    for (int i = 0; i < 12; ++i)
        exercise(projection, 2+i%5, 2+(i*3)%7, 6589+i);
    for (int n : {13,16,23,31,32,3}) exercise(projection, n,n, 901+n);
    for (int width : {7, 16, 33, 64}) exercise(projection, width, 6, 810+width, true);
    std::puts("PASS surface projection: 22 meshes, 1408 frames, bitwise positions/history/velocity");
}
