#pragma once

#if defined(BALL_SIMULATOR_NO_STDLIB)
using uint8_t = unsigned char;
using int32_t = int;
using uint32_t = unsigned int;
using int64_t = long long;
using uint64_t = unsigned long long;
#else
#include <cmath>
#include <cstdint>
#endif

namespace ball_simulator {

constexpr float kSmallNumber = 1.e-8f;
constexpr float kKindaSmallNumber = 1.e-4f;
constexpr float kPi = 3.14159265358979323846f;
constexpr float kTwoPi = 6.28318530717958647692f;
constexpr float kHalfPi = 1.57079632679489661923f;
constexpr float kRadToDeg = 180.0f / kPi;
constexpr float kDegToRad = kPi / 180.0f;
constexpr float kRadToRpm = 9.54929659f;
constexpr float kRpmToRad = 0.1047197551f;
constexpr float kKmhToCms = 100000.0f / 3600.0f;
constexpr float kCmsToKmh = 3600.0f / 100000.0f;
constexpr float kMetersToCm = 100.0f;
constexpr float kCmToMeters = 0.01f;
constexpr float kHalfWorldMax = 2097152.0f;

inline float bs_fabs(float x) {
	return x < 0.0f ? -x : x;
}

inline float bs_min(float a, float b) {
	return a < b ? a : b;
}

inline float bs_max(float a, float b) {
	return a > b ? a : b;
}

inline int32_t bs_min_i32(int32_t a, int32_t b) {
	return a < b ? a : b;
}

inline int32_t bs_max_i32(int32_t a, int32_t b) {
	return a > b ? a : b;
}

inline float bs_clamp(float v, float lo, float hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

inline int32_t bs_clamp_i32(int32_t v, int32_t lo, int32_t hi) {
	return v < lo ? lo : (v > hi ? hi : v);
}

inline float bs_sign(float v) {
	return v > 0.0f ? 1.0f : (v < 0.0f ? -1.0f : 0.0f);
}

inline float bs_lerp(float a, float b, float t) {
	return a + (b - a) * t;
}

inline float bs_map_range_clamped(float in_a, float in_b, float out_a, float out_b, float value) {
	const float denom = in_b - in_a;
	const float alpha = bs_fabs(denom) > kSmallNumber ? bs_clamp((value - in_a) / denom, 0.0f, 1.0f) : 0.0f;
	return bs_lerp(out_a, out_b, alpha);
}

inline bool bs_is_finite(float v) {
	union {
		float f;
		uint32_t u;
	} bits{ v };
	return (bits.u & 0x7f800000u) != 0x7f800000u;
}

#if defined(BALL_SIMULATOR_NO_STDLIB)

inline float bs_sqrt(float x) {
	if (x <= 0.0f) {
		return 0.0f;
	}
#if defined(__wasm__)
	return __builtin_sqrtf(x);
#else
	float g = x;
	for (int i = 0; i < 8; ++i) {
		g = 0.5f * (g + x / g);
	}
	return g;
#endif
}

inline int32_t bs_floor_to_int(float x) {
#if defined(__wasm__)
	return static_cast<int32_t>(__builtin_floorf(x));
#else
	int32_t i = static_cast<int32_t>(x);
	return (x < static_cast<float>(i)) ? (i - 1) : i;
#endif
}

inline float bs_wrap_pi(float x) {
	// Reduce angle to [-pi, pi] using double precision for stability.
	double d = static_cast<double>(x);
	const double two_pi = 6.28318530717958647692;
	const double pi = 3.14159265358979323846;
	const int64_t k = static_cast<int64_t>(d / two_pi);
	d -= static_cast<double>(k) * two_pi;
	while (d > pi) d -= two_pi;
	while (d < -pi) d += two_pi;
	return static_cast<float>(d);
}

inline float bs_sin(float x) {
	float a = bs_wrap_pi(x);
	if (a > kHalfPi) a = kPi - a;
	else if (a < -kHalfPi) a = -kPi - a;
	const double d = static_cast<double>(a);
	const double d2 = d * d;
	const double res = d * (1.0 - d2 * (1.0 / 6.0 - d2 * (1.0 / 120.0 - d2 * (1.0 / 5040.0 - d2 * (1.0 / 362880.0 - d2 / 39916800.0)))));
	return static_cast<float>(res);
}

inline float bs_cos(float x) {
	return bs_sin(x + kHalfPi);
}

inline float bs_atan(float z) {
	const bool neg = z < 0.0f;
	double x = neg ? -static_cast<double>(z) : static_cast<double>(z);
	double offset = 0.0;
	double sign = 1.0;
	if (x > 2.414213562373095) {
		offset = 1.5707963267948966;
		x = -1.0 / x;
	} else if (x > 0.41421356237309505) {
		offset = 0.7853981633974483;
		x = (x - 1.0) / (x + 1.0);
	}
	const double x2 = x * x;
	double poly = x * (1.0 - x2 * (1.0 / 3.0 - x2 * (1.0 / 5.0 - x2 * (1.0 / 7.0 - x2 * (1.0 / 9.0 - x2 * (1.0 / 11.0 - x2 / 13.0))))));
	double r = offset + sign * poly;
	return static_cast<float>(neg ? -r : r);
}

inline float bs_atan2(float y, float x) {
	if (x > 0.0f) return bs_atan(y / x);
	if (x < 0.0f && y >= 0.0f) return bs_atan(y / x) + kPi;
	if (x < 0.0f && y < 0.0f) return bs_atan(y / x) - kPi;
	if (y > 0.0f) return kHalfPi;
	if (y < 0.0f) return -kHalfPi;
	return 0.0f;
}

inline float bs_acos(float x) {
	const float c = bs_clamp(x, -1.0f, 1.0f);
	const float s = bs_sqrt(bs_max(0.0f, 1.0f - c * c));
	return bs_atan2(s, c);
}

inline float bs_exp(float x) {
	const double clamped = static_cast<double>(bs_clamp(x, -80.0f, 80.0f));
	const double ln2 = 0.69314718055994530942;
	int32_t k = static_cast<int32_t>(clamped >= 0.0 ? (clamped / ln2 + 0.5) : (clamped / ln2 - 0.5));
	double r = clamped - static_cast<double>(k) * ln2;
	double term = 1.0;
	double sum = 1.0;
	for (int i = 1; i <= 12; ++i) {
		term *= r / static_cast<double>(i);
		sum += term;
	}
	double scale = 1.0;
	if (k > 0) {
		for (int i = 0; i < k; ++i) scale *= 2.0;
	} else if (k < 0) {
		for (int i = 0; i < -k; ++i) scale *= 0.5;
	}
	return static_cast<float>(sum * scale);
}

#else

inline float bs_sqrt(float x) {
	return x <= 0.0f ? 0.0f : std::sqrt(x);
}

inline int32_t bs_floor_to_int(float x) {
	return static_cast<int32_t>(std::floor(x));
}

inline float bs_sin(float x) {
	return std::sin(x);
}

inline float bs_cos(float x) {
	return std::cos(x);
}

inline float bs_atan2(float y, float x) {
	return std::atan2(y, x);
}

inline float bs_acos(float x) {
	return std::acos(bs_clamp(x, -1.0f, 1.0f));
}

inline float bs_exp(float x) {
	return std::exp(x);
}

#endif

struct Vec3 {
	float x = 0.0f;
	float y = 0.0f;
	float z = 0.0f;

	constexpr Vec3() = default;
	constexpr Vec3(float px, float py, float pz) : x(px), y(py), z(pz) {}
	explicit constexpr Vec3(float v) : x(v), y(v), z(v) {}

	static constexpr Vec3 zero() { return { 0.0f, 0.0f, 0.0f }; }
	static constexpr Vec3 up() { return { 0.0f, 1.0f, 0.0f }; }
	static constexpr Vec3 forward() { return { 0.0f, 0.0f, -1.0f }; }
	static constexpr Vec3 right() { return { 1.0f, 0.0f, 0.0f }; }

	constexpr Vec3 operator+(const Vec3 &o) const { return { x + o.x, y + o.y, z + o.z }; }
	constexpr Vec3 operator-(const Vec3 &o) const { return { x - o.x, y - o.y, z - o.z }; }
	constexpr Vec3 operator-() const { return { -x, -y, -z }; }
	constexpr Vec3 operator*(float s) const { return { x * s, y * s, z * s }; }
	constexpr Vec3 operator/(float s) const { return { x / s, y / s, z / s }; }
	constexpr Vec3 operator*(const Vec3 &o) const { return { x * o.x, y * o.y, z * o.z }; }

	Vec3 &operator+=(const Vec3 &o) { x += o.x; y += o.y; z += o.z; return *this; }
	Vec3 &operator-=(const Vec3 &o) { x -= o.x; y -= o.y; z -= o.z; return *this; }
	Vec3 &operator*=(float s) { x *= s; y *= s; z *= s; return *this; }

	float size_squared() const { return x * x + y * y + z * z; }
	float size() const { return bs_sqrt(size_squared()); }
	float abs_max() const { return bs_max(bs_fabs(x), bs_max(bs_fabs(y), bs_fabs(z))); }
	bool contains_nan() const { return !bs_is_finite(x) || !bs_is_finite(y) || !bs_is_finite(z); }
	bool is_nearly_zero(float tol = kKindaSmallNumber) const {
		return bs_fabs(x) <= tol && bs_fabs(y) <= tol && bs_fabs(z) <= tol;
	}
	bool is_zero() const { return x == 0.0f && y == 0.0f && z == 0.0f; }

	Vec3 get_safe_normal(float tol = kSmallNumber) const {
		const float sq = size_squared();
		if (sq <= tol * tol) {
			return zero();
		}
		const float inv = 1.0f / bs_sqrt(sq);
		return { x * inv, y * inv, z * inv };
	}

	Vec3 clamped_to_max_size(float max_size) const {
		if (max_size < kKindaSmallNumber) {
			return zero();
		}
		const float sq = size_squared();
		if (sq > max_size * max_size) {
			const float scale = max_size / bs_sqrt(sq);
			return { x * scale, y * scale, z * scale };
		}
		return *this;
	}

	static float dot(const Vec3 &a, const Vec3 &b) {
		return a.x * b.x + a.y * b.y + a.z * b.z;
	}

	static Vec3 cross(const Vec3 &a, const Vec3 &b) {
		return {
			a.y * b.z - a.z * b.y,
			a.z * b.x - a.x * b.z,
			a.x * b.y - a.y * b.x,
		};
	}

	static Vec3 lerp(const Vec3 &a, const Vec3 &b, float t) {
		return { bs_lerp(a.x, b.x, t), bs_lerp(a.y, b.y, t), bs_lerp(a.z, b.z, t) };
	}
};

inline constexpr Vec3 operator*(float s, const Vec3 &v) {
	return { v.x * s, v.y * s, v.z * s };
}

struct Quat {
	float x = 0.0f;
	float y = 0.0f;
	float z = 0.0f;
	float w = 1.0f;

	constexpr Quat() = default;
	constexpr Quat(float px, float py, float pz, float pw) : x(px), y(py), z(pz), w(pw) {}

	static constexpr Quat identity() { return { 0.0f, 0.0f, 0.0f, 1.0f }; }

	static Quat from_axis_angle(const Vec3 &axis, float angle_rad) {
		const Vec3 n = axis.get_safe_normal();
		if (n.is_zero() || bs_fabs(angle_rad) <= kSmallNumber) {
			return identity();
		}
		const float half = 0.5f * angle_rad;
		const float s = bs_sin(half);
		const float c = bs_cos(half);
		return { n.x * s, n.y * s, n.z * s, c };
	}

	float size_squared() const { return x * x + y * y + z * z + w * w; }
	bool contains_nan() const { return !bs_is_finite(x) || !bs_is_finite(y) || !bs_is_finite(z) || !bs_is_finite(w); }
	bool is_normalized() const { return bs_fabs(1.0f - size_squared()) < 0.01f; }

	Quat normalized() const {
		const float sq = size_squared();
		if (sq <= kSmallNumber) {
			return identity();
		}
		const float inv = 1.0f / bs_sqrt(sq);
		return { x * inv, y * inv, z * inv, w * inv };
	}

	Quat operator*(const Quat &q) const {
		return {
			w * q.x + x * q.w + y * q.z - z * q.y,
			w * q.y - x * q.z + y * q.w + z * q.x,
			w * q.z + x * q.y - y * q.x + z * q.w,
			w * q.w - x * q.x - y * q.y - z * q.z,
		};
	}

	Vec3 rotate_vector(const Vec3 &v) const {
		const Vec3 qv(x, y, z);
		const Vec3 t = 2.0f * Vec3::cross(qv, v);
		return v + w * t + Vec3::cross(qv, t);
	}

	static float dot(const Quat &a, const Quat &b) {
		return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
	}

	static Quat slerp(const Quat &a, const Quat &b, float t) {
		float raw_cos = dot(a, b);
		Quat target = b;
		if (raw_cos < 0.0f) {
			raw_cos = -raw_cos;
			target = { -b.x, -b.y, -b.z, -b.w };
		}
		float s0 = 1.0f - t;
		float s1 = t;
		if (raw_cos < 0.9999f) {
			const float omega = bs_acos(bs_clamp(raw_cos, -1.0f, 1.0f));
			const float inv_sin = 1.0f / bs_sin(omega);
			s0 = bs_sin((1.0f - t) * omega) * inv_sin;
			s1 = bs_sin(t * omega) * inv_sin;
		}
		return Quat(
			s0 * a.x + s1 * target.x,
			s0 * a.y + s1 * target.y,
			s0 * a.z + s1 * target.z,
			s0 * a.w + s1 * target.w).normalized();
	}
};

// Right-handed Y-up (Godot convention: Forward = -Z, Right = +X, Up = +Y).
// Yaw=0 points along -Z, Pitch>0 pitches upward (+Y).
inline float direction_to_yaw_rad(const Vec3 &dir) {
	return bs_atan2(-dir.x, -dir.z);
}

inline float direction_to_pitch_rad(const Vec3 &dir) {
	const float horiz = bs_sqrt(dir.x * dir.x + dir.z * dir.z);
	return bs_atan2(dir.y, horiz);
}

inline Vec3 yaw_pitch_to_direction(float yaw_rad, float pitch_rad) {
	const float cp = bs_cos(pitch_rad);
	const float sp = bs_sin(pitch_rad);
	const float sy = bs_sin(yaw_rad);
	const float cy = bs_cos(yaw_rad);
	return Vec3(-sy * cp, sp, -cy * cp).get_safe_normal();
}

// Convert world-space vector into local basis of (yaw, pitch) where:
// local.x = forward, local.y = right, local.z = up (matching Master-Mono SolveBestVelocityToTarget ErrorLocal).
inline Vec3 world_to_aim_local(const Vec3 &world_vec, float yaw_rad, float pitch_rad) {
	const Vec3 fwd = yaw_pitch_to_direction(yaw_rad, pitch_rad);
	const Vec3 right = Vec3(bs_cos(yaw_rad), 0.0f, -bs_sin(yaw_rad)).get_safe_normal();
	const Vec3 up = Vec3::cross(right, fwd).get_safe_normal();
	return {
		Vec3::dot(world_vec, fwd),
		Vec3::dot(world_vec, right),
		Vec3::dot(world_vec, up),
	};
}

} // namespace ball_simulator
