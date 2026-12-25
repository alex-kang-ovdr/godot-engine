#pragma once

// Open Cloth Sim 기법 #2 (LayeredSpring) 구현 헤더.
// 이 헤더는 solver.hpp 내부의 namespace ez 블록에서 ez::Vec 및 ez::dot 정의 직후에 포함된다.
// 표준 헤더(<algorithm>, <array>, <chrono>, <cmath>, <cstdint>, <vector>)는 solver.hpp 상단에서 포함된다.
// 1) Track A: 이중 시트(겉감+안감)의 중립면(Mid-Surface) 법선 추정 및 투영 유틸리티
// 2) Track B: 외곽 천 입자와 내곽 참조 삼각형 사이의 단방향(또는 질량 가중) 법선 분리 제약

// ConstraintProfile::cross와 이름 충돌을 피하기 위한 레이어드 전용 외적 헬퍼.
inline Vec layered_cross(Vec a, Vec b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x,
    };
}

// 벡터 길이의 안전한 정규화. 퇴화 벡터(길이^2 <= 1e-12)는 fallback 반환.
inline Vec layered_normalize(Vec v, Vec fallback = {0.f, 1.f, 0.f}) {
    const float sq = dot(v, v);
    if (sq > 1.e-12f && std::isfinite(sq)) {
        return v * (1.f / std::sqrt(sq));
    }
    return fallback;
}

// [Track B - 내부 링크]
// 단일 솔버 메시 안에서 외곽 입자(outer)와 내곽 삼각형(inner[0..2])의 순서를 유지한다.
// outer_share == 1.0 이면 외곽 입자만 밀어내는 완전 단방향 제약이고,
// outer_share <  1.0 이면 (1 - outer_share) 비율의 반작용을 내곽 삼각형 정점에 질량 가중 분배한다.
struct LayeredLink {
    int outer = -1;
    int inner[3] = {-1, -1, -1};
    float bary[3] = {1.f, 0.f, 0.f};
    float normal_sign = 1.f;
    float min_gap = 0.f;          // 솔버 내부 단위
    float max_gap = -1.f;         // max_gap > min_gap 일 때만 과도한 박리 방지 상한 활성화
    float stiffness = 0.9f;       // 최소 간격 위반 시 복원 강도 [0, 1]
    float max_stiffness = 0.25f;  // 최대 간격 초과 시 당김 강도 [0, 1]
    float outer_share = 1.f;      // 외곽 입자 보정 분담 비율 [0, 1]
    Vec fallback_normal{0.f, 1.f, 0.f};
};

// [Track B - 외부 링크]
// 별도 시트/캐릭터 메시의 라이브 내곽 정점 버퍼(external_ref_pos)를 참조해
// 외곽 입자가 내곽 천(또는 가슴/갑옷 백킹 시트) 뒤로 관통·역전되지 않도록 분리한다.
struct ExternalLayeredLink {
    int outer = -1;
    int inner[3] = {-1, -1, -1};
    float bary[3] = {1.f, 0.f, 0.f};
    float normal_sign = 1.f;
    float min_gap = 0.f;
    float max_gap = -1.f;
    float stiffness = 0.9f;
    float max_stiffness = 0.25f;
    Vec fallback_normal{0.f, 1.f, 0.f};
};

// 자동 최근접 삼각형 바인딩 옵션.
struct LayeredBindOptions {
    float min_gap = 0.6f;           // 기본 목표 최소 간격
    float min_gap_floor = 0.25f;    // 휴지 간격 클램프 시에도 보장할 하한
    float max_gap = -1.f;           // 음수이면 박리 상한 비활성화
    float rest_gap_ratio = 0.65f;   // 휴지 간격 대비 최소 간격 비율
    float max_bind_dist = 18.f;     // 이 거리보다 먼 내곽 삼각형은 바인딩 제외
    float stiffness = 0.9f;         // 최소 간격 위반 보정 강도
    float max_stiffness = 0.25f;    // 최대 간격 초과 보정 강도
    float outer_share = 1.f;        // 내부 링크에서 외곽 입자 보정 비율
    Vec outward_hint{0.f, 0.f, 0.f};// 0이 아니면 법선 부호를 이 방향과 양(+)의 내적으로 정렬
    bool clamp_to_rest_gap = true;  // 프레임 0 팝핑 방지를 위해 min_gap <= rest_gap으로 제한
    int inner_vertex_offset = 0;    // 다중 내곽 메시를 한 버퍼에 이어 붙일 때 정점 오프셋
};

// 프레임 단위 레이어드 제약 검수 및 성능 통계.
struct LayeredStats {
    int internal_count = 0;
    int external_count = 0;
    int corrections = 0;
    int pre_inversions = 0;         // 제약 보정 전 법선 간격 < 0 인 건수
    int post_inversions = 0;        // 제약 보정 후에도 법선 간격 < 0 인 건수
    float pre_min_gap = 1.e9f;      // 제약 보정 전 최소 부호 법선 간격
    float post_min_gap = 1.e9f;     // 제약 보정 후 최소 부호 법선 간격
    int64_t last_solve_ns = 0;      // 이번 스텝 제약 해결 누적 시간(ns)

    // 링크 개수(internal/external_count)는 유지하고 프레임 누적 통계만 초기화한다.
    void reset_step() {
        corrections = 0;
        pre_inversions = 0;
        post_inversions = 0;
        pre_min_gap = 1.e9f;
        post_min_gap = 1.e9f;
        last_solve_ns = 0;
    }
};

// Ericson Voronoi 영역 분기 기반 삼각형 최근접점 및 무게중심 좌표(u, v, w) 계산.
// p와 가장 가까운 삼각형 위 점 q = a*u + b*v + c*w (u+v+w=1, 각 [0,1])를 반환한다.
inline Vec closest_point_on_triangle(Vec p, Vec a, Vec b, Vec c, float &u, float &v, float &w) {
    const Vec ab = b - a;
    const Vec ac = c - a;
    const Vec ap = p - a;
    const float d1 = dot(ab, ap);
    const float d2 = dot(ac, ap);
    // 꼭짓점 A 영역
    if (d1 <= 0.f && d2 <= 0.f) {
        u = 1.f; v = 0.f; w = 0.f;
        return a;
    }

    const Vec bp = p - b;
    const float d3 = dot(ab, bp);
    const float d4 = dot(ac, bp);
    // 꼭짓점 B 영역
    if (d3 >= 0.f && d4 <= d3) {
        u = 0.f; v = 1.f; w = 0.f;
        return b;
    }

    // 변 AB 영역
    const float vc = d1 * d4 - d3 * d2;
    if (vc <= 0.f && d1 >= 0.f && d3 <= 0.f) {
        const float denom = d1 - d3;
        v = (std::abs(denom) > 1.e-12f) ? (d1 / denom) : 0.f;
        u = 1.f - v;
        w = 0.f;
        return a + ab * v;
    }

    const Vec cp = p - c;
    const float d5 = dot(ab, cp);
    const float d6 = dot(ac, cp);
    // 꼭짓점 C 영역
    if (d6 >= 0.f && d5 <= d6) {
        u = 0.f; v = 0.f; w = 1.f;
        return c;
    }

    // 변 AC 영역
    const float vb = d5 * d2 - d1 * d6;
    if (vb <= 0.f && d2 >= 0.f && d6 <= 0.f) {
        const float denom = d2 - d6;
        w = (std::abs(denom) > 1.e-12f) ? (d2 / denom) : 0.f;
        u = 1.f - w;
        v = 0.f;
        return a + ac * w;
    }

    // 변 BC 영역
    const float va = d3 * d6 - d5 * d4;
    if (va <= 0.f && (d4 - d3) >= 0.f && (d5 - d6) >= 0.f) {
        const float denom = (d4 - d3) + (d5 - d6);
        w = (std::abs(denom) > 1.e-12f) ? ((d4 - d3) / denom) : 0.f;
        u = 0.f;
        v = 1.f - w;
        return b + (c - b) * w;
    }

    // 삼각형 내부 영역
    const float sum = va + vb + vc;
    if (std::abs(sum) <= 1.e-12f) {
        u = 1.f; v = 0.f; w = 0.f;
        return a;
    }
    const float inv = 1.f / sum;
    v = vb * inv;
    w = vc * inv;
    u = 1.f - v - w;
    return a * u + b * v + c * w;
}

// 외곽 입자 배열을 내곽 참조 삼각형 메시의 최근접점에 자동 바인딩해 외부 링크를 생성한다.
inline std::vector<ExternalLayeredLink> build_external_layered_links(
    const std::vector<Vec> &outer_rest,
    const std::vector<float> &outer_inv_mass,
    const std::vector<Vec> &inner_rest,
    const int32_t *inner_indices,
    int inner_index_count,
    const LayeredBindOptions &opt) {
    std::vector<ExternalLayeredLink> out;
    if (!inner_indices || inner_index_count < 3 || inner_rest.size() < 3) return out;
    const int inner_vcount = static_cast<int>(inner_rest.size());
    const int outer_vcount = static_cast<int>(outer_rest.size());
    const float max_dist_sq = opt.max_bind_dist * opt.max_bind_dist;
    const float hint_sq = dot(opt.outward_hint, opt.outward_hint);
    const bool has_hint = hint_sq > 1.e-8f;
    const Vec hint_n = has_hint ? opt.outward_hint * (1.f / std::sqrt(hint_sq)) : Vec{0.f, 0.f, 0.f};

    for (int oi = 0; oi < outer_vcount; ++oi) {
        // 고정(핀) 입자는 시뮬레이션으로 이동하지 않으므로 레이어드 링크를 생성하지 않는다.
        if (oi >= static_cast<int>(outer_inv_mass.size()) || outer_inv_mass[oi] <= 0.f) continue;
        const Vec p = outer_rest[oi];
        float best_d2 = max_dist_sq + 1.f;
        bool found = false;
        ExternalLayeredLink best{};

        for (int k = 0; k + 2 < inner_index_count; k += 3) {
            const int i0 = inner_indices[k];
            const int i1 = inner_indices[k + 1];
            const int i2 = inner_indices[k + 2];
            if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= inner_vcount || i1 >= inner_vcount || i2 >= inner_vcount) continue;
            const Vec a = inner_rest[i0];
            const Vec b = inner_rest[i1];
            const Vec c = inner_rest[i2];
            const Vec fn = layered_cross(b - a, c - a);
            const float fn_sq = dot(fn, fn);
            // 면적이 사실상 0인 퇴화 삼각형은 법선이 불안정하므로 제외한다.
            if (fn_sq <= 1.e-10f) continue;

            float u = 0.f, v = 0.f, w = 0.f;
            const Vec q = closest_point_on_triangle(p, a, b, c, u, v, w);
            const Vec diff = p - q;
            const float d2 = dot(diff, diff);
            if (d2 > max_dist_sq || d2 >= best_d2) continue;

            const Vec unit_n = fn * (1.f / std::sqrt(fn_sq));
            // outward_hint가 있으면 힌트 방향을 외곽(+법선)으로 통일하고,
            // 없으면 휴지 자세에서 외곽 입자가 놓인 쪽을 외곽으로 선택한다.
            const float sign = has_hint
                ? (dot(unit_n, hint_n) >= 0.f ? 1.f : -1.f)
                : (dot(diff, unit_n) >= 0.f ? 1.f : -1.f);
            const Vec oriented_n = unit_n * sign;
            const float rest_gap = dot(diff, oriented_n);

            // 힌트 기준 깊숙이 반대면에 있는 삼각형은 잘못된 페어링이므로 제외한다.
            if (has_hint && rest_gap < -opt.max_bind_dist * 0.5f) continue;

            float target_min_gap = std::max(opt.min_gap_floor, opt.min_gap);
            if (opt.clamp_to_rest_gap && rest_gap > opt.min_gap_floor) {
                // 정지 자세 간격이 충분하면 팝핑이 없도록 rest_gap 이하로 제한한다.
                target_min_gap = std::min(rest_gap, std::max(opt.min_gap, rest_gap * opt.rest_gap_ratio));
            }

            best_d2 = d2;
            found = true;
            best.outer = oi;
            best.inner[0] = i0 + opt.inner_vertex_offset;
            best.inner[1] = i1 + opt.inner_vertex_offset;
            best.inner[2] = i2 + opt.inner_vertex_offset;
            best.bary[0] = u;
            best.bary[1] = v;
            best.bary[2] = w;
            best.normal_sign = sign;
            best.min_gap = target_min_gap;
            best.max_gap = opt.max_gap;
            best.stiffness = std::clamp(opt.stiffness, 0.f, 1.f);
            best.max_stiffness = std::clamp(opt.max_stiffness, 0.f, 1.f);
            best.fallback_normal = oriented_n;
        }
        if (found) out.push_back(best);
    }
    return out;
}

// 단일 솔버 메시 안의 다중 레이어(외곽 정점 ID 목록 ↔ 내곽 삼각형 인덱스)를 자동 바인딩한다.
inline std::vector<LayeredLink> build_internal_layered_links(
    const std::vector<Vec> &rest,
    const std::vector<float> &inv_mass,
    const std::vector<int> &outer_ids,
    const int32_t *inner_indices,
    int inner_index_count,
    const LayeredBindOptions &opt) {
    std::vector<LayeredLink> out;
    if (!inner_indices || inner_index_count < 3 || rest.size() < 3) return out;
    const int vcount = static_cast<int>(rest.size());
    const float max_dist_sq = opt.max_bind_dist * opt.max_bind_dist;
    const float hint_sq = dot(opt.outward_hint, opt.outward_hint);
    const bool has_hint = hint_sq > 1.e-8f;
    const Vec hint_n = has_hint ? opt.outward_hint * (1.f / std::sqrt(hint_sq)) : Vec{0.f, 0.f, 0.f};

    for (int oi : outer_ids) {
        if (oi < 0 || oi >= vcount || oi >= static_cast<int>(inv_mass.size()) || inv_mass[oi] <= 0.f) continue;
        const Vec p = rest[oi];
        float best_d2 = max_dist_sq + 1.f;
        bool found = false;
        LayeredLink best{};

        for (int k = 0; k + 2 < inner_index_count; k += 3) {
            const int i0 = inner_indices[k];
            const int i1 = inner_indices[k + 1];
            const int i2 = inner_indices[k + 2];
            if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= vcount || i1 >= vcount || i2 >= vcount) continue;
            // 자기 자신이 속한 삼각형과의 자기 바인딩 방지.
            if (i0 == oi || i1 == oi || i2 == oi) continue;
            const Vec a = rest[i0];
            const Vec b = rest[i1];
            const Vec c = rest[i2];
            const Vec fn = layered_cross(b - a, c - a);
            const float fn_sq = dot(fn, fn);
            if (fn_sq <= 1.e-10f) continue;

            float u = 0.f, v = 0.f, w = 0.f;
            const Vec q = closest_point_on_triangle(p, a, b, c, u, v, w);
            const Vec diff = p - q;
            const float d2 = dot(diff, diff);
            if (d2 > max_dist_sq || d2 >= best_d2) continue;

            const Vec unit_n = fn * (1.f / std::sqrt(fn_sq));
            const float sign = has_hint
                ? (dot(unit_n, hint_n) >= 0.f ? 1.f : -1.f)
                : (dot(diff, unit_n) >= 0.f ? 1.f : -1.f);
            const Vec oriented_n = unit_n * sign;
            const float rest_gap = dot(diff, oriented_n);
            if (has_hint && rest_gap < -opt.max_bind_dist * 0.5f) continue;

            float target_min_gap = std::max(opt.min_gap_floor, opt.min_gap);
            if (opt.clamp_to_rest_gap && rest_gap > opt.min_gap_floor) {
                target_min_gap = std::min(rest_gap, std::max(opt.min_gap, rest_gap * opt.rest_gap_ratio));
            }

            best_d2 = d2;
            found = true;
            best.outer = oi;
            best.inner[0] = i0;
            best.inner[1] = i1;
            best.inner[2] = i2;
            best.bary[0] = u;
            best.bary[1] = v;
            best.bary[2] = w;
            best.normal_sign = sign;
            best.min_gap = target_min_gap;
            best.max_gap = opt.max_gap;
            best.stiffness = std::clamp(opt.stiffness, 0.f, 1.f);
            best.max_stiffness = std::clamp(opt.max_stiffness, 0.f, 1.f);
            best.outer_share = std::clamp(opt.outer_share, 0.f, 1.f);
            best.fallback_normal = oriented_n;
        }
        if (found) out.push_back(best);
    }
    return out;
}

// [Track A - 이중 시트 중립면 프레임]
// 3x3 공분산 행렬의 최소 고유값 축을 법선(가장 얇은 두께 방향)으로 추출한다.
struct MidSurfaceFrame {
    Vec center{0.f, 0.f, 0.f};
    Vec normal{0.f, 1.f, 0.f};
    bool valid = false;
};

inline MidSurfaceFrame compute_midsurface_frame(const Vec *points, int count) {
    MidSurfaceFrame out{};
    if (!points || count < 3) return out;
    Vec mean{0.f, 0.f, 0.f};
    for (int i = 0; i < count; ++i) mean += points[i];
    mean = mean * (1.f / static_cast<float>(count));

    // 대칭 3x3 공분산 행렬 C = (1/N) * sum(d * d^T) 구성.
    float a[3][3] = {};
    for (int i = 0; i < count; ++i) {
        const Vec d = points[i] - mean;
        a[0][0] += d.x * d.x; a[0][1] += d.x * d.y; a[0][2] += d.x * d.z;
        a[1][1] += d.y * d.y; a[1][2] += d.y * d.z;
        a[2][2] += d.z * d.z;
    }
    const float inv_n = 1.f / static_cast<float>(count);
    a[0][0] *= inv_n; a[0][1] *= inv_n; a[0][2] *= inv_n;
    a[1][1] *= inv_n; a[1][2] *= inv_n; a[2][2] *= inv_n;
    a[1][0] = a[0][1]; a[2][0] = a[0][2]; a[2][1] = a[1][2];

    // 야코비 고유값 분해 (최대 32회 회전으로 고정밀 대각화).
    float v[3][3] = {{1.f, 0.f, 0.f}, {0.f, 1.f, 0.f}, {0.f, 0.f, 1.f}};
    for (int sweep = 0; sweep < 32; ++sweep) {
        int p = 0, q = 1;
        float max_off = std::abs(a[0][1]);
        if (std::abs(a[0][2]) > max_off) { p = 0; q = 2; max_off = std::abs(a[0][2]); }
        if (std::abs(a[1][2]) > max_off) { p = 1; q = 2; max_off = std::abs(a[1][2]); }
        if (max_off < 1.e-10f) break;

        const float app = a[p][p], aqq = a[q][q], apq = a[p][q];
        const float tau = (aqq - app) / (2.f * apq);
        const float t = (tau >= 0.f)
            ? (1.f / (tau + std::sqrt(1.f + tau * tau)))
            : (-1.f / (-tau + std::sqrt(1.f + tau * tau)));
        const float c = 1.f / std::sqrt(1.f + t * t);
        const float s = t * c;

        a[p][p] = app - t * apq;
        a[q][q] = aqq + t * apq;
        a[p][q] = a[q][p] = 0.f;
        for (int r = 0; r < 3; ++r) {
            if (r == p || r == q) continue;
            const float arp = a[r][p], arq = a[r][q];
            a[r][p] = a[p][r] = c * arp - s * arq;
            a[r][q] = a[q][r] = s * arp + c * arq;
        }
        for (int r = 0; r < 3; ++r) {
            const float vrp = v[r][p], vrq = v[r][q];
            v[r][p] = c * vrp - s * vrq;
            v[r][q] = s * vrp + c * vrq;
        }
    }

    // 최소 고유값에 대응하는 열 벡터가 시트의 가장 얇은 방향(법선)이다.
    int min_idx = 0;
    if (a[1][1] < a[min_idx][min_idx]) min_idx = 1;
    if (a[2][2] < a[min_idx][min_idx]) min_idx = 2;

    out.center = mean;
    out.normal = layered_normalize({v[0][min_idx], v[1][min_idx], v[2][min_idx]});
    out.valid = true;
    return out;
}

// 정점 배열을 중립면(center, normal)에 투영하고 부호 있는 높이(두께)를 추출한다.
// 복원 시: p = out_proj[i] + frame.normal * out_signed_height[i]
inline bool project_to_midsurface(
    const std::vector<Vec> &points,
    const MidSurfaceFrame &frame,
    std::vector<Vec> &out_proj,
    std::vector<float> &out_signed_height) {
    if (!frame.valid || points.empty()) return false;
    out_proj.resize(points.size());
    out_signed_height.resize(points.size());
    for (size_t i = 0; i < points.size(); ++i) {
        const float h = dot(points[i] - frame.center, frame.normal);
        out_signed_height[i] = h;
        out_proj[i] = points[i] - frame.normal * h;
    }
    return true;
}

// [Track B - 런타임 제약 솔버]
// 등록된 내부/외부 LayeredLink를 순회하며 법선 방향 순서(g >= min_gap, 필요 시 g <= max_gap)를 보장한다.
// 링크가 모두 비어 있으면 즉시 반환해 기존 솔버 경로에 0 ns 오버헤드를 유지한다.
inline void solve_layered_constraints(
    std::vector<Vec> &current,
    std::vector<Vec> &previous,
    const std::vector<float> &inv_mass,
    const std::vector<LayeredLink> &layered,
    const std::vector<ExternalLayeredLink> &external_layered,
    const std::vector<Vec> &external_ref_pos,
    LayeredStats &stats,
    bool record_stats = true) {
    stats.internal_count = static_cast<int>(layered.size());
    stats.external_count = static_cast<int>(external_layered.size());
    if (layered.empty() && external_layered.empty()) return;

    const auto t0 = std::chrono::steady_clock::now();
    const bool has_prev = previous.size() == current.size();
    const int n = static_cast<int>(current.size());
    const int ref_n = static_cast<int>(external_ref_pos.size());

    // 1. 외부 참조 메시 기반 분리 제약 (예: 쇼군 태슬↔어깨갑옷, 힙플랩↔허리천, 이브 넥타이↔가슴·앞플랩)
    for (const ExternalLayeredLink &link : external_layered) {
        if (link.outer < 0 || link.outer >= n || link.outer >= static_cast<int>(inv_mass.size())) continue;
        if (inv_mass[link.outer] <= 0.f) continue;
        const int i0 = link.inner[0], i1 = link.inner[1], i2 = link.inner[2];
        if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= ref_n || i1 >= ref_n || i2 >= ref_n) continue;

        const Vec a = external_ref_pos[i0];
        const Vec b = external_ref_pos[i1];
        const Vec c = external_ref_pos[i2];
        const Vec q = a * link.bary[0] + b * link.bary[1] + c * link.bary[2];
        const Vec nrm = layered_normalize(layered_cross(b - a, c - a) * link.normal_sign, link.fallback_normal);

        Vec &xo = current[link.outer];
        float g = dot(xo - q, nrm);
        if (record_stats) {
            if (g < stats.pre_min_gap) stats.pre_min_gap = g;
            if (g < 0.f) ++stats.pre_inversions;
        }

        if (g < link.min_gap) {
            const float push = (link.min_gap - g) * link.stiffness;
            if (push > 0.f) {
                const Vec corr = nrm * push;
                xo += corr;
                // 과잉 법선 반발 속도로 인한 떨림을 줄이기 위해 previous에도 절반을 반영(접선 속도는 보존).
                if (has_prev) previous[link.outer] += corr * 0.5f;
                g += push;
                ++stats.corrections;
            }
        } else if (link.max_gap > link.min_gap && g > link.max_gap) {
            const float pull = (g - link.max_gap) * link.max_stiffness;
            if (pull > 0.f) {
                const Vec corr = nrm * (-pull);
                xo += corr;
                if (has_prev) previous[link.outer] += corr * 0.5f;
                g -= pull;
                ++stats.corrections;
            }
        }

        if (record_stats) {
            if (g < stats.post_min_gap) stats.post_min_gap = g;
            if (g < 0.f) ++stats.post_inversions;
        }
    }

    // 2. 동일 솔버 메시 내부 레이어 분리 제약 (outer_share < 1.0이면 질량 가중 반작용 분배)
    for (const LayeredLink &link : layered) {
        if (link.outer < 0 || link.outer >= n || link.outer >= static_cast<int>(inv_mass.size())) continue;
        const float wo = inv_mass[link.outer];
        const int i0 = link.inner[0], i1 = link.inner[1], i2 = link.inner[2];
        if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= n || i1 >= n || i2 >= n) continue;

        const Vec a = current[i0];
        const Vec b = current[i1];
        const Vec c = current[i2];
        const Vec q = a * link.bary[0] + b * link.bary[1] + c * link.bary[2];
        const Vec nrm = layered_normalize(layered_cross(b - a, c - a) * link.normal_sign, link.fallback_normal);

        Vec &xo = current[link.outer];
        float g = dot(xo - q, nrm);
        if (record_stats) {
            if (g < stats.pre_min_gap) stats.pre_min_gap = g;
            if (g < 0.f) ++stats.pre_inversions;
        }

        float delta = 0.f;
        if (g < link.min_gap) {
            delta = (link.min_gap - g) * link.stiffness;
        } else if (link.max_gap > link.min_gap && g > link.max_gap) {
            delta = -((g - link.max_gap) * link.max_stiffness);
        }

        if (std::abs(delta) > 0.f) {
            const float share_o = (wo > 0.f) ? std::clamp(link.outer_share, 0.f, 1.f) : 0.f;
            float inner_w[3] = {
                inv_mass[i0] * link.bary[0] * link.bary[0],
                inv_mass[i1] * link.bary[1] * link.bary[1],
                inv_mass[i2] * link.bary[2] * link.bary[2],
            };
            const float inner_w_sum = inner_w[0] + inner_w[1] + inner_w[2];

            // 내곽 삼각형이 모두 고정되어 있으면 전체 보정을 외곽 입자에 집중시킨다.
            const float eff_outer = (inner_w_sum > 1.e-12f) ? share_o : (wo > 0.f ? 1.f : 0.f);
            const float eff_inner = (wo > 0.f) ? (1.f - eff_outer) : (inner_w_sum > 1.e-12f ? 1.f : 0.f);

            float applied = 0.f;
            if (eff_outer > 0.f && wo > 0.f) {
                const float move_o = delta * eff_outer;
                const Vec corr_o = nrm * move_o;
                xo += corr_o;
                if (has_prev) previous[link.outer] += corr_o * 0.5f;
                applied += move_o;
            }
            if (eff_inner > 0.f && inner_w_sum > 1.e-12f) {
                // 무게중심 좌표 가중치와 역질량 비례로 내곽 삼각형 세 정점에 반작용을 분배한다.
                const float move_i = -delta * eff_inner;
                float q_shift = 0.f;
                const int ids[3] = {i0, i1, i2};
                for (int k = 0; k < 3; ++k) {
                    if (inv_mass[ids[k]] <= 0.f || link.bary[k] <= 0.f) continue;
                    const float coeff = (inv_mass[ids[k]] * link.bary[k]) / inner_w_sum;
                    const float step_k = move_i * coeff;
                    const Vec corr_k = nrm * step_k;
                    current[ids[k]] += corr_k;
                    if (has_prev) previous[ids[k]] += corr_k * 0.5f;
                    q_shift += step_k * link.bary[k];
                }
                applied -= q_shift;
            }
            g += applied;
            ++stats.corrections;
        }

        if (record_stats) {
            if (g < stats.post_min_gap) stats.post_min_gap = g;
            if (g < 0.f) ++stats.post_inversions;
        }
    }

    const auto t1 = std::chrono::steady_clock::now();
    stats.last_solve_ns += std::chrono::duration_cast<std::chrono::nanoseconds>(t1 - t0).count();
}
