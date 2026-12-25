#include "../surface.hpp"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

using namespace ez;

// LayeredSpring 네이티브 코어 단위 테스트 및 마이크로 벤치마크.
// 실행 결과는 EXIT=0 이어야 하며, 링크 수(0/10/50/200)별 ns/step, ns/link 수치를 출력한다.
static void check(bool ok, const char *what) {
    if (!ok) {
        std::fprintf(stderr, "FAILED: %s\n", what);
        std::exit(1);
    }
}

static bool nearf(float a, float b, float tol = 1.e-4f) {
    return std::fabs(a - b) <= tol;
}

static bool nearv(Vec a, Vec b, float tol = 1.e-4f) {
    return dot(a - b, a - b) <= tol * tol;
}

// 1. Ericson Voronoi 최근접점 및 무게중심 좌표 검증.
static void test_closest_point() {
    Vec a{0, 0, 0}, b{4, 0, 0}, c{0, 4, 0};
    float u = 0, v = 0, w = 0;

    // 내부 점 투영
    Vec q = closest_point_on_triangle({1, 1, 5}, a, b, c, u, v, w);
    check(nearv(q, {1, 1, 0}) && nearf(u + v + w, 1.f) && u >= 0 && v >= 0 && w >= 0, "interior projection");

    // 변 AB 투영
    q = closest_point_on_triangle({2, -3, 1}, a, b, c, u, v, w);
    check(nearv(q, {2, 0, 0}) && nearf(w, 0.f) && nearf(u, 0.5f) && nearf(v, 0.5f), "edge AB projection");

    // 꼭짓점 C 영역
    q = closest_point_on_triangle({-2, 8, -1}, a, b, c, u, v, w);
    check(nearv(q, c) && nearf(w, 1.f) && nearf(u, 0.f) && nearf(v, 0.f), "vertex C projection");

    // 빗변 BC 투영
    q = closest_point_on_triangle({4, 4, 0}, a, b, c, u, v, w);
    check(nearv(q, {2, 2, 0}) && nearf(u, 0.f) && nearf(v, 0.5f) && nearf(w, 0.5f), "edge BC projection");
}

// 2. 외부 참조 메시 자동 바인딩 및 관통 역전 복원 + max_gap 상한 + 핀 불변성 검증.
static void test_external_layered_and_limits() {
    std::vector<Vec> inner_rest = {
        {-5, 0, 0}, {5, 0, 0}, {-5, 10, 0}, {5, 10, 0}
    };
    std::vector<int32_t> inner_tris = {0, 1, 2, 1, 3, 2}; // 법선 +Z

    std::vector<Vec> outer_rest = {
        {0, 1, 1.0f},  // [0] 핀 고정 (z=1.0)
        {0, 5, 1.0f},  // [1] 자유 입자 (z=1.0)
        {1, 8, 2.5f},  // [2] 자유 입자 (z=2.5)
    };
    std::vector<float> outer_im = {0.f, 1.f, 1.f};

    LayeredBindOptions opt;
    opt.min_gap = 0.6f;
    opt.min_gap_floor = 0.25f;
    opt.max_gap = 3.0f;
    opt.rest_gap_ratio = 0.7f;
    opt.max_bind_dist = 10.f;
    opt.stiffness = 1.0f;
    opt.max_stiffness = 0.5f;
    opt.outward_hint = {0, 0, 1};
    opt.clamp_to_rest_gap = true;

    auto links = build_external_layered_links(
        outer_rest, outer_im, inner_rest, inner_tris.data(), int(inner_tris.size()), opt);
    // 핀 입자 [0]은 제외되어 2개 링크만 생성되어야 한다.
    check(links.size() == 2, "external link count skips pinned particle");

    Solver s;
    s.current = outer_rest;
    s.previous = outer_rest;
    s.inv_mass = outer_im;
    s.external_layered = links;
    s.external_ref_pos = inner_rest;
    s.prepare(0.5f, 0.2f);

    // 의도적으로 [1]을 내곽 뒤(z=-1.5)로 관통시키고, [2]를 max_gap(3.0) 바깥(z=6.0)으로 이격시킨다.
    s.current[0].z = -1.0f; // 핀 입자는 제약 보정 대상이 아니다.
    s.current[1].z = -1.5f;
    s.previous[1].z = -1.5f;
    s.current[2].z = 6.0f;
    s.previous[2].z = 6.0f;

    s.reset_layered_stats();
    s.solve_layered(true);
    check(nearf(s.current[0].z, -1.0f), "pinned particle remains untouched");
    check(s.layered_stats.pre_inversions == 1, "pre_inversions detected penetration");
    check(s.layered_stats.post_inversions == 0, "post_inversions resolved penetration");
    check(s.current[1].z >= links[0].min_gap - 1.e-4f, "min_gap enforced");
    // max_gap=3.0, 현재 z=6.0, stiffness=0.5 -> z=4.5로 당겨져야 한다.
    check(nearf(s.current[2].z, 4.5f), "max_gap pull enforced");
    // 반발 감쇠가 previous[1].z에도 절반 반영됐는지 확인.
    check(s.previous[1].z > -1.5f, "normal bounce velocity damped in previous");
}

// 3. 단일 메시 내부 링크: 단방향(outer_share=1.0) vs 질량 가중 양방향(outer_share=0.7) 검증.
static void test_internal_layered_share() {
    auto run_case = [](float outer_share) {
        Solver s;
        s.current = {
            {-5, 0, 0}, {5, 0, 0}, {0, 10, 0}, // 내곽 삼각형 [0,1,2]
            {0, 3, -1.0f}                       // 외곽 입자 [3]이 뒤로 관통
        };
        s.previous = s.current;
        s.inv_mass = {1.f, 1.f, 1.f, 1.f};
        LayeredLink lk{};
        lk.outer = 3;
        lk.inner[0] = 0; lk.inner[1] = 1; lk.inner[2] = 2;
        lk.bary[0] = 0.35f; lk.bary[1] = 0.35f; lk.bary[2] = 0.30f;
        lk.normal_sign = 1.f;
        lk.min_gap = 0.5f;
        lk.stiffness = 1.0f;
        lk.outer_share = outer_share;
        lk.fallback_normal = {0, 0, 1};
        s.layered.push_back(lk);
        s.prepare(0.5f, 0.2f);
        s.reset_layered_stats();
        s.solve_layered(true);
        return s;
    };

    Solver uni = run_case(1.0f);
    check(nearf(uni.current[0].z, 0.f) && nearf(uni.current[1].z, 0.f) && nearf(uni.current[2].z, 0.f),
          "unidirectional leaves inner vertices stationary");
    check(nearf(uni.current[3].z, 0.5f), "unidirectional pushes outer to min_gap");

    Solver bi = run_case(0.7f);
    check(bi.current[0].z < 0.f && bi.current[1].z < 0.f && bi.current[2].z < 0.f,
          "bidirectional distributes recoil to inner triangle");
    check(bi.layered_stats.post_inversions == 0, "bidirectional resolves inversion");
}

// 4. Solver::step(width 1,4,8), Surface::step_xpbd, Surface::project(Phase O+Q) 전 경로 및 무링크 동일성 검증.
static void test_all_solver_paths_and_parity() {
    auto build_surface = [](bool with_layered) {
        Surface surf;
        // 3x3 간단한 천 그리드 (z=1.0 평면)
        for (int r = 0; r < 3; ++r) {
            for (int c = 0; c < 3; ++c) {
                surf.sim.current.push_back({float(c * 2), float(-r * 2), 1.0f});
                surf.sim.inv_mass.push_back(r == 0 ? 0.f : 1.f);
                surf.weights.push_back(r == 0 ? 0.f : 1.f);
                surf.travel.push_back(r == 0 ? 0.f : 20.f);
            }
        }
        std::vector<int32_t> tris = {
            0, 1, 3, 1, 4, 3, 1, 2, 4, 2, 5, 4,
            3, 4, 6, 4, 7, 6, 4, 5, 7, 5, 8, 7
        };
        check(surf.topology(tris.data(), int(tris.size()), 0.9f, 0.8f, 0.2f), "surface topology");
        if (with_layered) {
            std::vector<Vec> ref = {{-5, -10, 0}, {10, -10, 0}, {-5, 5, 0}, {10, 5, 0}};
            std::vector<int32_t> rtris = {0, 1, 2, 1, 3, 2};
            LayeredBindOptions opt;
            opt.min_gap = 0.8f;
            opt.min_gap_floor = 0.4f;
            opt.outward_hint = {0, 0, 1};
            opt.stiffness = 1.0f;
            surf.sim.external_layered = build_external_layered_links(
                surf.rest_pos, surf.sim.inv_mass, ref, rtris.data(), int(rtris.size()), opt);
            surf.sim.external_ref_pos = ref;
        }
        surf.sim.prepare(0.5f, 0.2f);
        return surf;
    };

    for (int width : {1, 4, 8}) {
        Surface base = build_surface(false);
        Surface layered = build_surface(true);
        // -Z 방향 강한 외력으로 내곽(z=0) 뒤로 밀어본다.
        for (int f = 0; f < 30; ++f) {
            base.sim.reset_layered_stats();
            base.sim.step(1.f / 60.f, {0, -50, -600}, 0.05f, {}, 1, width, 2, f % 2);
            layered.sim.reset_layered_stats();
            layered.sim.step(1.f / 60.f, {0, -50, -600}, 0.05f, {}, 1, width, 2, f % 2);
        }
        // 무링크 표면은 z < 0 으로 관통해야 하며, 레이어드 표면은 z >= 0.79 유지해야 한다.
        check(base.sim.current[7].z < 0.f, "baseline penetrates without layeredspring");
        check(layered.sim.current[7].z >= 0.79f && layered.sim.layered_stats.post_inversions == 0,
              "Solver::step enforces layered separation across SIMD widths");
    }

    // XPBD 경로
    Surface xpbd = build_surface(true);
    for (int f = 0; f < 30; ++f) {
        xpbd.sim.reset_layered_stats();
        xpbd.step_xpbd(1.f / 60.f, {0, -50, -600}, 0.05f, {}, 2);
    }
    check(xpbd.sim.current[7].z >= 0.79f && xpbd.sim.layered_stats.post_inversions == 0,
          "Surface::step_xpbd enforces layered separation");

    // Phase O+Q project 경로
    Surface proj = build_surface(true);
    proj.sim.current[7].z = -3.0f;
    proj.sim.reset_layered_stats();
    proj.project({}, true);
    check(proj.sim.current[7].z >= 0.79f && proj.sim.layered_stats.post_inversions == 0,
          "Surface::project (Phase O+Q) enforces layered separation");

    // 링크가 없을 때 솔버 수치 및 stats 0 ns 확인
    Surface empty_l = build_surface(false);
    empty_l.sim.reset_layered_stats();
    empty_l.sim.step(1.f / 60.f, {0, -981, 0}, 0.05f, {}, 1, 8, 1, 0);
    check(empty_l.sim.active_layered_count() == 0 && empty_l.sim.layered_stats.last_solve_ns == 0,
          "zero overhead when no layered links exist");
}

// 5. Track A: 이중 시트 중립면 법선 추정 및 부호 있는 높이 복원 오차 검증.
static void test_midsurface_projection() {
    // 두께 ±0.35cm 를 가진 기울어진 이중 평면 시트 (법선 = normalize(0, 1, 2))
    const Vec true_n = layered_normalize({0.f, 1.f, 2.f});
    const Vec t1 = layered_normalize({1.f, 0.f, 0.f});
    const Vec t2 = layered_normalize(layered_cross(true_n, t1));
    std::vector<Vec> pts;
    for (int r = 0; r < 6; ++r) {
        for (int c = 0; c < 6; ++c) {
            const Vec base = t1 * float(c * 4) + t2 * float(r * 4);
            pts.push_back(base + true_n * 0.35f);
            pts.push_back(base - true_n * 0.35f);
        }
    }
    const MidSurfaceFrame frame = compute_midsurface_frame(pts.data(), int(pts.size()));
    check(frame.valid, "midsurface frame valid");
    check(std::fabs(dot(frame.normal, true_n)) > 0.9999f, "midsurface normal recovers thinnest axis");

    std::vector<Vec> proj;
    std::vector<float> heights;
    check(project_to_midsurface(pts, frame, proj, heights), "project_to_midsurface succeeds");
    float max_err = 0.f;
    for (size_t i = 0; i < pts.size(); ++i) {
        const Vec recon = proj[i] + frame.normal * heights[i];
        max_err = std::max(max_err, std::sqrt(dot(pts[i] - recon, pts[i] - recon)));
    }
    check(max_err < 1.e-4f, "midsurface reconstruction error < 1e-4");
}

// 6. 입자별 충돌 활성 마스크(collision_enabled) 검증:
//    캡슐 내부에 놓인 두 자유 입자 중 [0](비활성)은 밀려나지 않고, [1](활성)만 밀려나야 하며
//    active_collidable_count() == 1 및 Surface::project() 제외 동작을 함께 확인한다.
static void test_collision_mask() {
    Capsule cap{};
    cap.a = {0.f, -5.f, 0.f};
    cap.b = {0.f, 5.f, 0.f};
    cap.ra = 5.f;
    cap.rb = 5.f;

    Solver s;
    s.current = {{0.f, 0.f, 1.f}, {0.f, 0.f, 1.f}};
    s.previous = s.current;
    s.inv_mass = {1.f, 1.f};
    s.collision_enabled = {0, 1};
    s.prepare(0.5f, 0.2f);
    check(s.movable_count() == 2, "both particles are movable");
    check(s.active_collidable_count() == 1, "only masked-on particle is collidable");

    s.project_contacts({cap}, 1.f / 60.f, 1);
    check(nearv(s.current[0], {0.f, 0.f, 1.f}), "collision-disabled particle is not pushed out");
    check(s.current[1].z >= 5.49f, "collision-enabled particle is pushed outside capsule radius + particle radius");

    // Phase O+Q project()에서도 충돌 비활성 입자 [0]의 목표점이 캡슐 안에 있어도 강제 투영되지 않아야 한다.
    Surface surf;
    surf.sim.current = {{-1.f, 0.f, 1.f}, {1.f, 0.f, 1.f}, {0.f, 6.f, 0.f}};
    surf.sim.inv_mass = {1.f, 1.f, 0.f};
    surf.sim.collision_enabled = {0, 1, 1};
    surf.weights = {1.f, 1.f, 0.f};
    surf.travel = {20.f, 20.f, 0.f};
    std::vector<int32_t> tris = {0, 1, 2};
    check(surf.topology(tris.data(), int(tris.size()), 0.5f, 0.5f, 0.0f), "collision mask surface topology");
    surf.sim.prepare(0.5f, 0.2f);
    surf.targets = surf.sim.current;
    surf.sim.current[0] = {-1.f, 0.f, -2.f};
    surf.sim.current[1] = {1.f, 0.f, -2.f};
    surf.sim.previous = surf.sim.current;
    surf.project({cap}, false);
    check(surf.sim.current[0].z < -1.9f, "project() leaves collision-disabled particle unprojected");
    // 충돌 활성 입자 [1]은 목표점({1,0,1}) 기준 법선({+0.707,0,+0.707})의 접평면(dot(offset,n)==0)으로 투영되어 {2.5,0,-0.5}로 밀려나야 한다.
    check(surf.sim.current[1].x > 2.4f && surf.sim.current[1].z > surf.sim.current[0].z + 1.0f,
          "project() projects collision-enabled particle out along normal");
}

// 7. C++ 마이크로 벤치마크: 링크 수 0/10/50/200 x 2,000 스텝.
static void bench_layered() {
    std::vector<Vec> ref = {{-50, -50, 0}, {50, -50, 0}, {-50, 50, 0}, {50, 50, 0}};
    std::vector<int32_t> rtris = {0, 1, 2, 1, 3, 2};
    constexpr int ITERS = 2000;
    for (int count : {0, 10, 50, 200}) {
        Solver s;
        const int n = std::max(1, count);
        s.current.resize(n);
        s.previous.resize(n);
        s.inv_mass.assign(n, 1.f);
        for (int i = 0; i < n; ++i) {
            s.current[i] = {float((i % 20) - 10) * 1.5f, float((i / 20) - 5) * 1.5f, (i % 2 == 0) ? -0.3f : 0.9f};
            s.previous[i] = s.current[i];
        }
        if (count > 0) {
            LayeredBindOptions opt;
            opt.min_gap = 0.6f;
            opt.min_gap_floor = 0.25f;
            opt.max_bind_dist = 100.f;
            opt.outward_hint = {0, 0, 1};
            opt.stiffness = 0.9f;
            s.external_layered = build_external_layered_links(
                s.current, s.inv_mass, ref, rtris.data(), int(rtris.size()), opt);
            s.external_ref_pos = ref;
        }
        s.prepare(0.5f, 0.2f);
        const auto t0 = std::chrono::steady_clock::now();
        for (int it = 0; it < ITERS; ++it) {
            // 매 스텝 절반 입자가 살짝 관통하도록 교란해 실제 보정 분기까지 측정한다.
            if (count > 0) s.current[(it * 7) % n].z = -0.25f;
            s.reset_layered_stats();
            s.solve_layered(true);
        }
        const auto ns = std::chrono::duration_cast<std::chrono::nanoseconds>(
            std::chrono::steady_clock::now() - t0).count();
        const double ns_per_step = double(ns) / double(ITERS);
        const double ns_per_link = count > 0 ? ns_per_step / double(count) : 0.0;
        std::printf("BENCH layered links=%3d steps=%d ns_per_step=%.1f ns_per_link=%.1f\n",
            count, ITERS, ns_per_step, ns_per_link);
    }
}

int main() {
    test_closest_point();
    test_external_layered_and_limits();
    test_internal_layered_share();
    test_all_solver_paths_and_parity();
    test_midsurface_projection();
    test_collision_mask();
    bench_layered();
    std::printf("PASS layered_test (closest_point, external, internal, solver/xpbd/project, midsurface, collision_mask)\n");
    return 0;
}
