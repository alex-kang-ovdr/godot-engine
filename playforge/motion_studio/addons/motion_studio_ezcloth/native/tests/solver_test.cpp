#include "../solver.hpp"
#include <cstdio>
#include <cstdlib>

using namespace ez;

static void check(bool ok, const char *what) {
    if (!ok) {
        std::fprintf(stderr, "FAILED: %s\n", what);
        std::exit(1);
    }
}

static bool near(Vec a, Vec b, float tolerance = 1.e-5f) {
    return dot(a - b, a - b) <= tolerance * tolerance;
}

static void independent_iterations(int width) {
    auto standard_result = [width](int count) {
        Solver s;
        s.current = {{0,0,0},{1.25f,0,0}};
        s.inv_mass = {0,1};
        s.standard = {{0,1,1,.5f}};
        s.standard_iterations = count;
        s.prepare(0,0);
        s.step(.01f,{},0,{},1,width);
        return s.current[1].x;
    };
    check(std::abs(standard_result(1)-standard_result(4))>1.e-4f,
          "standard iterations repeat Standard only");

    auto volume_error = [](int count) {
        Solver s;
        const std::vector<Vec> rest{{0,0,0},{1,0,0},{1,1,0},{0,1,0}};
        const std::vector<int32_t> triangles{0,1,2,0,3,2};
        std::vector<Vec> targets=rest;
        for (auto &v:targets) v={10,20+v.x,30+v.y};
        s.current=targets;
        s.current[2].x-=.15f;
        s.inv_mass={0,0,1,0};
        check(s.volume.build(rest,triangles,.25f),"iteration volume build");
        s.volume_strength=1.f;
        s.volume_iterations=count;
        s.project_volume(targets);
        return s.volume.max_error();
    };
    check(volume_error(4)<volume_error(1),"volume iterations repeat volume projection");

    auto stretch_result = [](int count) {
        Solver s;
        s.current={{0,0,0},{2,0,0}};
        s.inv_mass={0,1};
        s.stretch={{0,1,1,.5f}};
        s.stretch_iterations=count;
        s.prepare(0,0);
        s.step(.01f,{},0,{},1,1);
        return s.current[1].x;
    };
    check(stretch_result(3)<stretch_result(1),"stretch iterations repeat stretch only");

    auto bend_result = [](int count) {
        Solver s;
        s.current={{0,1,0},{1,1,0},{1,3,0}};
        s.inv_mass={1,0,1};
        s.bend={{{0,0,1,2},{.5f,.5f,-.5f,-.5f},{-.25f,-.25f,.5f,.5f}}};
        s.bend_iterations=count;
        s.prepare(0,0);
        s.step(.01f,{},0,{},1,1);
        return s.current[0].x;
    };
    check(bend_result(3)>bend_result(1),"bend iterations repeat bend only");

    auto distance_result = [](int count) {
        Solver s;
        s.current={{0,0,0},{2,0,0}};
        s.inv_mass={0,1};
        s.distance_springs={{1,1,.5f}};
        s.distance_iterations=count;
        s.shape={{0,0,0},{0,0,0}};
        s.normals={{0,1,0},{0,1,0}};
        s.prepare(0,0);
        s.step(.01f,{},0,{},1,1);
        return s.current[1].x;
    };
    check(distance_result(3)<distance_result(1),"distance iterations repeat distance only");
}

static void springs(int width) {
    auto length_after_step = [width](float initial, float scale) {
        Solver s;
        s.current = {{}, {initial,0,0}};
        s.inv_mass = {0,1};
        s.standard = {{0,1,1,.4f}};
        s.curve.enabled = true;
        s.prepare(0,0);
        check(s.set_standard_rest_scale(scale), "standard scale");
        s.step(.01f, {}, 0, {}, 1, width);
        check(near(s.current[0],{}), "nonlinear pin");
        return s.current[1].x;
    };
    check(std::abs(length_after_step(.8f,1.f)-.88f)<1.e-5f, "authored compression");
    check(std::abs(length_after_step(1.02f,1.f)-1.016f)<1.e-5f, "low tension");
    check(std::abs(length_after_step(1.125f,1.f)-1.05625f)<1.e-5f, "smooth midpoint");
    check(std::abs(length_after_step(1.3f,1.f)-1.03f)<1.e-5f, "high tension");
    check(std::abs(length_after_step(1.f,.8f)-.82f)<1.e-5f, "wet length precedes strain");

    Solver s;
    s.current = {{}, {0.5f,0,0}, {3,1,0}, {}, {1,0,0}, {}, {2,2,2}, {2,2,2}};
    s.inv_mass = {0,1,1,1,1,1,1,1};
    s.stretch = {{0,1,1,.5f}, {0,2,1,.8f}, {0,3,0,.5f}, {0,4,1,.5f}};
    s.distance_springs = {{6,1,1}, {7,-1,0,-10,.25f,1}};
    s.shape.resize(8);
    s.normals.resize(8, {0,1,0});
    s.prepare(0,0);
    const auto before = s.current;
    s.step(.01f, {}, 0, {}, 1, width);
    check(near(before[1], s.current[1]) && near(before[3], s.current[3]) &&
          near(before[4], s.current[4]), "slack, zero and exact-limit stretch");
    check(near(s.current[2], before[2] * (1.f - .8f * .05f / std::sqrt(10.f))), "stretch clamp");
    check(near(s.current[6], before[6] / std::sqrt(12.f)), "reference pose");
    check(near(s.current[7], {2,.25f,2}), "normal distance");

    Solver folded;
    folded.current = {{0,1,0}, {1,1,0}, {1,3,0}};
    folded.inv_mass = {1,0,1};
    folded.bend = {{{0,0,1,2}, {.5f,.5f,-.5f,-.5f}, {-.25f,-.25f,.5f,.5f}}};
    folded.prepare(0,0);
    folded.step(.01f, {}, 0, {}, 1, width, 3, 0);
    const float displacement = .5f * .05f * std::pow(3.f, -1.725f);
    check(near(folded.current[0], {displacement,1+displacement,0}) &&
          near(folded.current[1], {1,1,0}) &&
          near(folded.current[2], {1-displacement,3-displacement,0}), "bend aliases and pins");

    Solver packed;
    for (int i = 0; i < 23; ++i) {
        packed.current.push_back({float(i),0,0});
        packed.current.push_back({float(i),2,0});
        packed.inv_mass.push_back(i % 2 ? 0.f : 1.f);
        packed.inv_mass.push_back(1);
        packed.standard.push_back({2*i, 2*i+1, 1, 1});
    }
    packed.prepare(0,0);
    Solver scaled = packed;
    for (float w : {1.f, .5f, 0.f}) {
        check(scaled.set_mass_scale(1.f+w) && scaled.set_standard_rest_scale(1.f-.03f*w), "independent scales accepted");
        scaled.previous = scaled.current;
        scaled.step(.01f, {}, 0, {}, 1, width);
        for (int i=0; i<23; ++i)
            check(near(scaled.current[2*i+1]-scaled.current[2*i], {0,1.f-.03f*w,0}), "Standard shrink and restore");
    }
    packed.step(.01f, {}, 0, {}, 1, width);
    for (int i = 0; i < 23; ++i) {
        const float y = i % 2 ? 0.f : .5f;
        check(near(packed.current[2*i], {float(i),y,0}) &&
              near(packed.current[2*i+1], {float(i),y+1,0}), "fixed and free structural links");
    }
}

static Solver integrate(int width) {
    Solver s;
    for (int i = 0; i < 17; ++i) {
        s.current.push_back({float(i), 1, 2});
        s.previous.push_back({float(i) - .5f, 1, 2});
        s.inv_mass.push_back(float(i));
        s.forces.push_back({0,0,2});
    }
    s.prepare(.1f,.2f);
    s.step(.1f, {0,-10,0}, .2f, {}, 1, width);
    check(near(s.current[0], {0,1,2}), "pinned particle");
    for (int i = 1; i < 17; ++i) {
        check(near(s.current[i], {i+.4f,.9f,2+.02f*i}), "Verlet with nonuniform mass");
    }
    return s;
}

static Solver contacts(int width, Capsule c) {
    Solver s;
    for (int i = 0; i < 15; ++i) s.current.push_back({.2f * i,.3f,.4f * i});
    // Include an exact centerline point in a mixed packet.
    s.current[9] = {0,0,1};
    s.current.push_back({99,99,99});
    s.prepare(.1f,.5f);
    s.project_contacts({c}, .1f, width);
    check(near(s.current[15], {99,99,99}), "bounds rejection");
    for (const Vec &x : s.current) {
        const auto axis = c.b - c.a;
        const float sq = dot(axis,axis);
        Vec point, normal;
        float gap;
        btCloth::CapsuleContact(c.a,c.b,axis,sq > 0 ? 1.f/sq : 0,c.ra,c.rb,
                                x,.1f,point,normal,gap,sq);
        check(gap >= -1.e-5f, "contact projection");
    }
    check(std::fabs(s.previous[0].x + .05f) < 1.e-5f, "moving surface friction");
    return s;
}

int main() {
    const auto ref = integrate(1);
    for (int width : {1,4,8}) {
        springs(width);
        independent_iterations(width);
        Solver order;
        order.current = {{1,0,0}};
        order.prepare(0,0);
        order.step(.1f,{},0,{{{},{},2,2,{}}},1,width);
        check(near(order.previous[0], {2,0,0}) && near(order.current[0], {3,0,0}),
              "contact projection precedes Verlet");
        const auto result = integrate(width);
        for (int i = 0; i < 17; ++i) {
            check(near(ref.current[i], result.current[i], 0) &&
                  near(ref.previous[i], result.previous[i], 0), "exact integration parity");
        }
        for (Capsule c : {Capsule{{},{0,0,10},5,2,{1,0,0}},
                          Capsule{{},{0,0,10},3,3,{1,0,0}},
                          Capsule{{},{0,0,1},3,5,{1,0,0}},
                          Capsule{{},{},3,3,{1,0,0}}}) {
            const auto scalar = contacts(1,c), actual = contacts(width,c);
            for (int i = 0; i < 16; ++i) {
                check(near(actual.current[i],scalar.current[i]) &&
                      near(actual.previous[i],scalar.previous[i]), "packet and tail contact parity");
            }
        }
        std::printf("PASS width=%d Verlet standard stretch bend reference pose capsule friction\n", width);
    }
}
