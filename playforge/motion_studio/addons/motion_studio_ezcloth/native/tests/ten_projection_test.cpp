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
    Surface sparse = ref;
    SurfaceProjection selective;
    projection.prepare(got);
    selective.prepare(sparse, true);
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
            sparse.targets[i] = target;
            sparse.sim.previous[i] = got.sim.previous[i];
            sparse.sim.current[i] = p;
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
        selective.project(sparse, shapes, stretch);
        for (int i = 0; i < w*h; ++i) {
            equal(ref.sim.current[i], sparse.sim.current[i], "sparse position", w,h,frame,i);
            equal(ref.sim.previous[i], sparse.sim.previous[i], "sparse history", w,h,frame,i);
            equal(ref.sim.current[i], got.sim.current[i], "position", w,h,frame,i);
            equal(ref.sim.previous[i], got.sim.previous[i], "previous", w,h,frame,i);
            equal(ref.sim.current[i]-ref.sim.previous[i], got.sim.current[i]-got.sim.previous[i],
                  "velocity", w,h,frame,i);
        }
    }
}

// One local pull or capsule must wake dependent batches in the same sweep.
// Alternate execution order to reduce cache and clock bias in --bench mode.
static void local_activity(bool bench) {
    constexpr int w=32, count=w*w;
    Surface full;
    std::vector<int32_t> triangles;
    for (int i=0;i<count;++i) {
        full.sim.current.push_back({float(i%w),float(i/w),0});
        full.sim.inv_mass.push_back(i<w ? 0.f : 1.f);
        full.weights.push_back(full.sim.inv_mass.back());
        full.travel.push_back(i<w ? 0.f : 3.f);
        if (i%w<w-1 && i+w<count)
            triangles.insert(triangles.end(),{i,i+1,i+w,i+1,i+w+1,i+w});
    }
    if (!full.topology(triangles.data(),int(triangles.size()),1,1,1)) std::abort();
    full.sim.prepare(full.radius,.2f);
    Surface sparse=full;
    SurfaceProjection dense, selective;
    dense.prepare(full);
    selective.prepare(sparse,true);
    for (int mode=0;mode<4;++mode) {
        std::vector<double> times[2];
        const char *names[]={"idle","pull","contact","dense"};
        for (int f=0;f<(bench ? 1100 : 80);++f) {
            const int center=w+(f*137)%(count-w);
            full.sim.current=full.targets;
            if (mode==1) full.sim.current[center].z=5.f;
            if (mode==3) for (int i=w;i<count;++i) full.sim.current[i].z=float((i+f)%7)-3;
            std::vector<Capsule> shapes;
            if (mode==2) {
                auto c=full.targets[center];
                c.z=.25f;
                shapes.push_back({c,c,.4f,.4f,{}});
                full.sim.current[center].z=.20f;
            }
            full.sim.previous=full.targets;
            sparse.sim.current=full.sim.current;
            sparse.sim.previous=full.sim.previous;
            for (int i=0;i<2;++i) {
                int index=(i+f)%2;
                auto start=std::chrono::steady_clock::now();
                (index ? selective : dense).project(index ? sparse : full,shapes,true);
                auto elapsed=std::chrono::steady_clock::now()-start;
                if (bench && f>=100) times[index].push_back(std::chrono::duration<double,std::micro>(elapsed).count());
            }
            for (int j=0;j<count;++j) {
                equal(full.sim.current[j],sparse.sim.current[j],"local position",w,w,f,j);
                equal(full.sim.previous[j],sparse.sim.previous[j],"local history",w,w,f,j);
            }
        }
        if (bench) for (int i=0;i<2;++i) {
            auto &samples=times[i];
            std::sort(samples.begin(),samples.end());
            std::printf("BENCH %s sparse=%d median_us=%.2f p95_us=%.2f\n",names[mode],i,
                        samples[samples.size()/2],samples[samples.size()*95/100]);
        }
    }
    std::puts("PASS sparse projection: rest, pull, contact, dense, bitwise positions/history");
}

int main(int argc, char **argv) {
    local_activity(argc>1 && std::strcmp(argv[1],"--bench")==0);
    SurfaceProjection projection;
    for (int i = 0; i < 12; ++i)
        exercise(projection, 2+i%5, 2+(i*3)%7, 6589+i);
    for (int n : {13,16,23,31,32,3}) exercise(projection, n,n, 901+n);
    for (int width : {7, 16, 33, 64}) exercise(projection, width, 6, 810+width, true);
    std::puts("PASS surface projection: 22 meshes, 1408 frames, bitwise positions/history/velocity");
}
