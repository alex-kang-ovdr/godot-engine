#include "android_gles_renderer.h"
#include <fw.h>

#include <GLES3/gl3.h>
#include <android/log.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <unordered_map>
#include <vector>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "PT_GLES", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "PT_GLES", __VA_ARGS__)

namespace
{
static constexpr float kPi = 3.14159265358979323846f;
static constexpr float kDegToRad = kPi / 180.0f;

struct Mat4
{
	float m[16];
};

static Mat4 mat4Identity()
{
	Mat4 r{};
	r.m[0] = r.m[5] = r.m[10] = r.m[15] = 1.0f;
	return r;
}

static Mat4 mat4Mul(const Mat4& a, const Mat4& b)
{
	Mat4 out{};
	for (int col = 0; col < 4; ++col)
	{
		for (int row = 0; row < 4; ++row)
		{
			out.m[col * 4 + row] =
				a.m[0 * 4 + row] * b.m[col * 4 + 0] +
				a.m[1 * 4 + row] * b.m[col * 4 + 1] +
				a.m[2 * 4 + row] * b.m[col * 4 + 2] +
				a.m[3 * 4 + row] * b.m[col * 4 + 3];
		}
	}
	return out;
}

static Mat4 mat4Perspective(float fovDeg, float aspect, float zn, float zf)
{
	Mat4 out{};
	const float f = 1.0f / std::tan(fovDeg * 0.5f * kDegToRad);
	const float nf = 1.0f / (zn - zf);
	out.m[0] = f / std::max(aspect, 0.05f);
	out.m[5] = f;
	out.m[10] = (zf + zn) * nf;
	out.m[11] = -1.0f;
	out.m[14] = (2.0f * zf * zn) * nf;
	return out;
}

static Mat4 mat4Translate(float x, float y, float z)
{
	Mat4 r = mat4Identity();
	r.m[12] = x; r.m[13] = y; r.m[14] = z;
	return r;
}

static Mat4 mat4Scale(float sx, float sy, float sz)
{
	Mat4 r{};
	r.m[0] = sx; r.m[5] = sy; r.m[10] = sz; r.m[15] = 1.0f;
	return r;
}

static Mat4 mat4RotX(float deg)
{
	const float c = std::cos(deg * kDegToRad), s = std::sin(deg * kDegToRad);
	Mat4 r = mat4Identity();
	r.m[5] = c; r.m[6] = s; r.m[9] = -s; r.m[10] = c;
	return r;
}

static Mat4 mat4RotY(float deg)
{
	const float c = std::cos(deg * kDegToRad), s = std::sin(deg * kDegToRad);
	Mat4 r = mat4Identity();
	r.m[0] = c; r.m[2] = -s; r.m[8] = s; r.m[10] = c;
	return r;
}

static void computeCamBasis(const AndroidCamState& c, float right[3], float up[3], float fwd[3])
{
	const float az = c.azimuth * kDegToRad;
	const float el = c.elevation * kDegToRad;
	const float cAz = std::cos(az), sAz = std::sin(az);
	const float cEl = std::cos(el), sEl = std::sin(el);
	right[0] = cAz; right[1] = 0.0f; right[2] = -sAz;
	up[0] = -sEl * sAz; up[1] = cEl; up[2] = -sEl * cAz;
	fwd[0] = -cEl * sAz; fwd[1] = -sEl; fwd[2] = -cEl * cAz;
}

static Mat4 buildViewMatrix(const AndroidCamState& c)
{
	return mat4Mul(mat4Mul(mat4RotX(c.elevation), mat4RotY(-c.azimuth)), mat4Translate(-c.posX, -c.posY, -c.posZ));
}

static bool invertMat4(const float m[16], float invOut[16])
{
	float inv[16];
	inv[0] = m[5]*m[10]*m[15] - m[5]*m[11]*m[14] - m[9]*m[6]*m[15] + m[9]*m[7]*m[14] + m[13]*m[6]*m[11] - m[13]*m[7]*m[10];
	inv[4] = -m[4]*m[10]*m[15] + m[4]*m[11]*m[14] + m[8]*m[6]*m[15] - m[8]*m[7]*m[14] - m[12]*m[6]*m[11] + m[12]*m[7]*m[10];
	inv[8] = m[4]*m[9]*m[15] - m[4]*m[11]*m[13] - m[8]*m[5]*m[15] + m[8]*m[7]*m[13] + m[12]*m[5]*m[11] - m[12]*m[7]*m[9];
	inv[12] = -m[4]*m[9]*m[14] + m[4]*m[10]*m[13] + m[8]*m[5]*m[14] - m[8]*m[6]*m[13] - m[12]*m[5]*m[10] + m[12]*m[6]*m[9];
	inv[1] = -m[1]*m[10]*m[15] + m[1]*m[11]*m[14] + m[9]*m[2]*m[15] - m[9]*m[3]*m[14] - m[13]*m[2]*m[11] + m[13]*m[3]*m[10];
	inv[5] = m[0]*m[10]*m[15] - m[0]*m[11]*m[14] - m[8]*m[2]*m[15] + m[8]*m[3]*m[14] + m[12]*m[2]*m[11] - m[12]*m[3]*m[10];
	inv[9] = -m[0]*m[9]*m[15] + m[0]*m[11]*m[13] + m[8]*m[1]*m[15] - m[8]*m[3]*m[13] - m[12]*m[1]*m[11] + m[12]*m[3]*m[9];
	inv[13] = m[0]*m[9]*m[14] - m[0]*m[10]*m[13] - m[8]*m[1]*m[14] + m[8]*m[2]*m[13] + m[12]*m[1]*m[10] - m[12]*m[2]*m[9];
	inv[2] = m[1]*m[6]*m[15] - m[1]*m[7]*m[14] - m[5]*m[2]*m[15] + m[5]*m[3]*m[14] + m[13]*m[2]*m[7] - m[13]*m[3]*m[6];
	inv[6] = -m[0]*m[6]*m[15] + m[0]*m[7]*m[14] + m[4]*m[2]*m[15] - m[4]*m[3]*m[14] - m[12]*m[2]*m[7] + m[12]*m[3]*m[6];
	inv[10] = m[0]*m[5]*m[15] - m[0]*m[7]*m[13] - m[4]*m[1]*m[15] + m[4]*m[3]*m[13] + m[12]*m[1]*m[7] - m[12]*m[3]*m[5];
	inv[14] = -m[0]*m[5]*m[14] + m[0]*m[6]*m[13] + m[4]*m[1]*m[14] - m[4]*m[2]*m[13] - m[12]*m[1]*m[6] + m[12]*m[2]*m[5];
	inv[3] = -m[1]*m[6]*m[11] + m[1]*m[7]*m[10] + m[5]*m[2]*m[11] - m[5]*m[3]*m[10] - m[9]*m[2]*m[7] + m[9]*m[3]*m[6];
	inv[7] = m[0]*m[6]*m[11] - m[0]*m[7]*m[10] - m[4]*m[2]*m[11] + m[4]*m[3]*m[10] + m[8]*m[2]*m[7] - m[8]*m[3]*m[6];
	inv[11] = -m[0]*m[5]*m[11] + m[0]*m[7]*m[9] + m[4]*m[1]*m[11] - m[4]*m[3]*m[9] - m[8]*m[1]*m[7] + m[8]*m[3]*m[5];
	inv[15] = m[0]*m[5]*m[10] - m[0]*m[6]*m[9] - m[4]*m[1]*m[10] + m[4]*m[2]*m[9] + m[8]*m[1]*m[6] - m[8]*m[2]*m[5];

	float det = m[0]*inv[0] + m[1]*inv[4] + m[2]*inv[8] + m[3]*inv[12];
	if (std::fabs(det) < 1e-8f) return false;
	det = 1.0f / det;
	for (int i = 0; i < 16; ++i) invOut[i] = inv[i] * det;
	return true;
}

struct GpuGeom
{
	GLuint vao = 0;
	GLuint vbo = 0;
	GLuint ebo = 0;
	GLsizei indexCount = 0;
};

struct InstanceData
{
	float model[16];
	float color[4];
};

enum PrimKind
{
	PRIM_BOX = 0,
	PRIM_SPHERE,
	PRIM_CYLINDER,
	PRIM_CONE,
	PRIM_PLANE,
	PRIM_WEDGE,
	PRIM_CIRCLE,
	PRIM_COUNT
};

struct MeshKey
{
	uint64_t hash;
	int vCount;
	int iCount;
	bool operator==(const MeshKey& o) const
	{
		return hash == o.hash && vCount == o.vCount && iCount == o.iCount;
	}
};

struct MeshKeyHash
{
	size_t operator()(const MeshKey& k) const
	{
		size_t h = static_cast<size_t>(k.hash);
		h ^= static_cast<size_t>(k.vCount) * 31u + static_cast<size_t>(k.iCount) * 131u;
		return h;
	}
};

static uint64_t fnv1a64(const void* data, size_t len, uint64_t seed = 14695981039346656037ull)
{
	const uint8_t* p = static_cast<const uint8_t*>(data);
	uint64_t h = seed;
	for (size_t i = 0; i < len; ++i)
	{
		h ^= static_cast<uint64_t>(p[i]);
		h *= 1099511628211ull;
	}
	return h;
}

struct DebugVert
{
	float x, y, z;
	float r, g, b, a;
};

static AndroidCamState gCam;
static int gViewW = 1280;
static int gViewH = 720;
static bool gShowGrid = true;
static Mat4 gViewProj = mat4Identity();

static GLuint gLitProg = 0;
static GLuint gDebugProg = 0;
static GLint gLitUViewProj = -1;
static GLint gLitUCamPos = -1;
static GLint gDbgUViewProj = -1;

static GpuGeom gPrimGeoms[PRIM_COUNT];
static GLuint gInstVbo = 0;
static size_t gInstCap = 0;

static GLuint gDebugVao = 0;
static GLuint gDebugVbo = 0;
static size_t gDebugCap = 0;

struct PtrMeshEntry
{
	const unsigned int* indices;
	int vCount;
	int iCount;
	float sentinelFirst;
	float sentinelLast;
	MeshKey key;
};

static std::vector<InstanceData> gPrimBatches[PRIM_COUNT];
static std::unordered_map<MeshKey, GpuGeom, MeshKeyHash> gMeshCache;
static std::unordered_map<MeshKey, std::vector<InstanceData>, MeshKeyHash> gMeshBatches;
static std::unordered_map<const float*, PtrMeshEntry> gPtrToMeshKey;
static std::vector<InstanceData> gFrameInsts;
static std::vector<DebugVert> gLineVerts;
static std::vector<DebugVert> gPointVerts;
static std::vector<DebugVert> gGridVerts;

static GLuint compileShader(GLenum type, const char* src)
{
	GLuint sh = glCreateShader(type);
	glShaderSource(sh, 1, &src, nullptr);
	glCompileShader(sh);
	GLint ok = 0;
	glGetShaderiv(sh, GL_COMPILE_STATUS, &ok);
	if (!ok)
	{
		char log[512];
		glGetShaderInfoLog(sh, sizeof(log), nullptr, log);
		LOGE("Shader compile error: %s", log);
	}
	return sh;
}

static GLuint linkProgram(const char* vs, const char* fs)
{
	GLuint v = compileShader(GL_VERTEX_SHADER, vs);
	GLuint f = compileShader(GL_FRAGMENT_SHADER, fs);
	GLuint p = glCreateProgram();
	glAttachShader(p, v);
	glAttachShader(p, f);
	glLinkProgram(p);
	GLint ok = 0;
	glGetProgramiv(p, GL_LINK_STATUS, &ok);
	if (!ok)
	{
		char log[512];
		glGetProgramInfoLog(p, sizeof(log), nullptr, log);
		LOGE("Program link error: %s", log);
	}
	glDeleteShader(v);
	glDeleteShader(f);
	return p;
}

static GpuGeom uploadGeom(const std::vector<float>& interleavedPosNorm, const std::vector<uint32_t>& idx)
{
	GpuGeom g{};
	glGenVertexArrays(1, &g.vao);
	glBindVertexArray(g.vao);

	glGenBuffers(1, &g.vbo);
	glBindBuffer(GL_ARRAY_BUFFER, g.vbo);
	glBufferData(GL_ARRAY_BUFFER, interleavedPosNorm.size() * sizeof(float), interleavedPosNorm.data(), GL_STATIC_DRAW);
	glEnableVertexAttribArray(0);
	glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 6 * sizeof(float), reinterpret_cast<void*>(0));
	glEnableVertexAttribArray(1);
	glVertexAttribPointer(1, 3, GL_FLOAT, GL_FALSE, 6 * sizeof(float), reinterpret_cast<void*>(3 * sizeof(float)));

	glGenBuffers(1, &g.ebo);
	glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, g.ebo);
	glBufferData(GL_ELEMENT_ARRAY_BUFFER, idx.size() * sizeof(uint32_t), idx.data(), GL_STATIC_DRAW);

	// Bind shared instance VBO attributes (locations 2..6)
	glBindBuffer(GL_ARRAY_BUFFER, gInstVbo);
	for (int c = 0; c < 4; ++c)
	{
		glEnableVertexAttribArray(2 + c);
		glVertexAttribPointer(2 + c, 4, GL_FLOAT, GL_FALSE, sizeof(InstanceData), reinterpret_cast<void*>(c * 4 * sizeof(float)));
		glVertexAttribDivisor(2 + c, 1);
	}
	glEnableVertexAttribArray(6);
	glVertexAttribPointer(6, 4, GL_FLOAT, GL_FALSE, sizeof(InstanceData), reinterpret_cast<void*>(16 * sizeof(float)));
	glVertexAttribDivisor(6, 1);

	glBindVertexArray(0);
	g.indexCount = static_cast<GLsizei>(idx.size());
	return g;
}

static void destroyGeom(GpuGeom& g)
{
	if (g.ebo) glDeleteBuffers(1, &g.ebo);
	if (g.vbo) glDeleteBuffers(1, &g.vbo);
	if (g.vao) glDeleteVertexArrays(1, &g.vao);
	g = {};
}

static GpuGeom createUnitBox()
{
	// Unit cube [-0.5, +0.5]^3 (scale by 2*halfExtents = full extents)
	static const float faces[6][4][3] = {
		{{-0.5f,-0.5f, 0.5f}, { 0.5f,-0.5f, 0.5f}, { 0.5f, 0.5f, 0.5f}, {-0.5f, 0.5f, 0.5f}},
		{{ 0.5f,-0.5f,-0.5f}, {-0.5f,-0.5f,-0.5f}, {-0.5f, 0.5f,-0.5f}, { 0.5f, 0.5f,-0.5f}},
		{{ 0.5f,-0.5f, 0.5f}, { 0.5f,-0.5f,-0.5f}, { 0.5f, 0.5f,-0.5f}, { 0.5f, 0.5f, 0.5f}},
		{{-0.5f,-0.5f,-0.5f}, {-0.5f,-0.5f, 0.5f}, {-0.5f, 0.5f, 0.5f}, {-0.5f, 0.5f,-0.5f}},
		{{-0.5f, 0.5f, 0.5f}, { 0.5f, 0.5f, 0.5f}, { 0.5f, 0.5f,-0.5f}, {-0.5f, 0.5f,-0.5f}},
		{{-0.5f,-0.5f,-0.5f}, { 0.5f,-0.5f,-0.5f}, { 0.5f,-0.5f, 0.5f}, {-0.5f,-0.5f, 0.5f}},
	};
	static const float norms[6][3] = {
		{0,0,1}, {0,0,-1}, {1,0,0}, {-1,0,0}, {0,1,0}, {0,-1,0}
	};
	std::vector<float> v;
	std::vector<uint32_t> idx;
	for (int f = 0; f < 6; ++f)
	{
		uint32_t base = static_cast<uint32_t>(v.size() / 6);
		for (int c = 0; c < 4; ++c)
		{
			v.push_back(faces[f][c][0]); v.push_back(faces[f][c][1]); v.push_back(faces[f][c][2]);
			v.push_back(norms[f][0]);    v.push_back(norms[f][1]);    v.push_back(norms[f][2]);
		}
		idx.push_back(base + 0); idx.push_back(base + 1); idx.push_back(base + 2);
		idx.push_back(base + 0); idx.push_back(base + 2); idx.push_back(base + 3);
	}
	return uploadGeom(v, idx);
}

static GpuGeom createUnitSphere(int stacks = 12, int slices = 18)
{
	std::vector<float> v;
	std::vector<uint32_t> idx;
	for (int i = 0; i <= stacks; ++i)
	{
		float phi = kPi * static_cast<float>(i) / static_cast<float>(stacks);
		float y = std::cos(phi), sr = std::sin(phi);
		for (int j = 0; j <= slices; ++j)
		{
			float th = 2.0f * kPi * static_cast<float>(j) / static_cast<float>(slices);
			float x = sr * std::cos(th), z = sr * std::sin(th);
			v.push_back(x); v.push_back(y); v.push_back(z);
			v.push_back(x); v.push_back(y); v.push_back(z);
		}
	}
	for (int i = 0; i < stacks; ++i)
	{
		for (int j = 0; j < slices; ++j)
		{
			uint32_t a = i * (slices + 1) + j;
			uint32_t b = a + slices + 1;
			idx.push_back(a); idx.push_back(b); idx.push_back(a + 1);
			idx.push_back(b); idx.push_back(b + 1); idx.push_back(a + 1);
		}
	}
	return uploadGeom(v, idx);
}

static GpuGeom createUnitCylinder(int slices = 18)
{
	std::vector<float> v;
	std::vector<uint32_t> idx;
	for (int i = 0; i <= slices; ++i)
	{
		float th = 2.0f * kPi * static_cast<float>(i) / static_cast<float>(slices);
		float cx = std::cos(th), sz = std::sin(th);
		v.push_back(cx); v.push_back( 0.5f); v.push_back(sz); v.push_back(cx); v.push_back(0); v.push_back(sz);
		v.push_back(cx); v.push_back(-0.5f); v.push_back(sz); v.push_back(cx); v.push_back(0); v.push_back(sz);
	}
	for (int i = 0; i < slices; ++i)
	{
		uint32_t a = i * 2;
		idx.push_back(a); idx.push_back(a + 1); idx.push_back(a + 2);
		idx.push_back(a + 1); idx.push_back(a + 3); idx.push_back(a + 2);
	}
	// Top & bottom caps
	for (int cap = 0; cap < 2; ++cap)
	{
		float ny = (cap == 0) ? 1.0f : -1.0f;
		float py = (cap == 0) ? 0.5f : -0.5f;
		uint32_t center = static_cast<uint32_t>(v.size() / 6);
		v.push_back(0); v.push_back(py); v.push_back(0); v.push_back(0); v.push_back(ny); v.push_back(0);
		for (int i = 0; i <= slices; ++i)
		{
			float th = 2.0f * kPi * static_cast<float>(i) / static_cast<float>(slices);
			v.push_back(std::cos(th)); v.push_back(py); v.push_back(std::sin(th));
			v.push_back(0); v.push_back(ny); v.push_back(0);
		}
		for (int i = 0; i < slices; ++i)
		{
			if (cap == 0) { idx.push_back(center); idx.push_back(center + 1 + i + 1); idx.push_back(center + 1 + i); }
			else          { idx.push_back(center); idx.push_back(center + 1 + i); idx.push_back(center + 1 + i + 1); }
		}
	}
	return uploadGeom(v, idx);
}

static GpuGeom createUnitCone(int slices = 18)
{
	std::vector<float> v;
	std::vector<uint32_t> idx;
	for (int i = 0; i < slices; ++i)
	{
		float t0 = 2.0f * kPi * static_cast<float>(i) / static_cast<float>(slices);
		float t1 = 2.0f * kPi * static_cast<float>(i + 1) / static_cast<float>(slices);
		float tm = 0.5f * (t0 + t1);
		float nx = std::cos(tm), nz = std::sin(tm), ny = 0.5f;
		float nl = std::sqrt(nx*nx + ny*ny + nz*nz);
		nx /= nl; ny /= nl; nz /= nl;
		uint32_t base = static_cast<uint32_t>(v.size() / 6);
		v.push_back(0); v.push_back(0.5f); v.push_back(0); v.push_back(nx); v.push_back(ny); v.push_back(nz);
		v.push_back(std::cos(t1)); v.push_back(-0.5f); v.push_back(std::sin(t1)); v.push_back(nx); v.push_back(ny); v.push_back(nz);
		v.push_back(std::cos(t0)); v.push_back(-0.5f); v.push_back(std::sin(t0)); v.push_back(nx); v.push_back(ny); v.push_back(nz);
		idx.push_back(base); idx.push_back(base + 1); idx.push_back(base + 2);
	}
	return uploadGeom(v, idx);
}

static GpuGeom createUnitPlane()
{
	std::vector<float> v = {
		-0.5f, 0, -0.5f,  0, 1, 0,
		 0.5f, 0, -0.5f,  0, 1, 0,
		 0.5f, 0,  0.5f,  0, 1, 0,
		-0.5f, 0,  0.5f,  0, 1, 0,
	};
	std::vector<uint32_t> idx = { 0, 2, 1, 0, 3, 2 };
	return uploadGeom(v, idx);
}

static GpuGeom createUnitWedge()
{
	const float p[6][3] = {
		{0, 0.5f, 0.5f}, {0, 0.5f, -0.5f}, {-0.5f, -0.5f, 0.5f}, {-0.5f, -0.5f, -0.5f},
		{0.5f, -0.5f, 0.5f}, {0.5f, -0.5f, -0.5f}
	};
	const int tris[8][3] = {
		{0,2,4}, {1,5,3}, {0,1,3}, {0,3,2}, {0,4,5}, {0,5,1}, {2,3,5}, {2,5,4}
	};
	std::vector<float> v;
	std::vector<uint32_t> idx;
	for (int t = 0; t < 8; ++t)
	{
		const float* a = p[tris[t][0]], *b = p[tris[t][1]], *c = p[tris[t][2]];
		float e1[3] = { b[0]-a[0], b[1]-a[1], b[2]-a[2] };
		float e2[3] = { c[0]-a[0], c[1]-a[1], c[2]-a[2] };
		float nx = e1[1]*e2[2] - e1[2]*e2[1], ny = e1[2]*e2[0] - e1[0]*e2[2], nz = e1[0]*e2[1] - e1[1]*e2[0];
		float l = std::sqrt(nx*nx + ny*ny + nz*nz);
		if (l > 1e-6f) { nx /= l; ny /= l; nz /= l; }
		uint32_t base = static_cast<uint32_t>(v.size() / 6);
		for (int k = 0; k < 3; ++k)
		{
			const float* pt = p[tris[t][k]];
			v.push_back(pt[0]); v.push_back(pt[1]); v.push_back(pt[2]);
			v.push_back(nx); v.push_back(ny); v.push_back(nz);
		}
		idx.push_back(base); idx.push_back(base + 1); idx.push_back(base + 2);
	}
	return uploadGeom(v, idx);
}

static GpuGeom createUnitCircle(int slices = 24)
{
	std::vector<float> v = { 0, 0, 0, 0, 1, 0 };
	std::vector<uint32_t> idx;
	for (int i = 0; i <= slices; ++i)
	{
		float th = 2.0f * kPi * static_cast<float>(i) / static_cast<float>(slices);
		v.push_back(std::cos(th)); v.push_back(0); v.push_back(std::sin(th));
		v.push_back(0); v.push_back(1); v.push_back(0);
	}
	for (int i = 0; i < slices; ++i)
	{
		idx.push_back(0); idx.push_back(i + 2); idx.push_back(i + 1);
	}
	return uploadGeom(v, idx);
}

static void buildGridVerts()
{
	gGridVerts.clear();
	const int half = 40;
	const float step = 2.0f;
	for (int i = -half; i <= half; ++i)
	{
		float p = i * step;
		float a = (i == 0) ? 0.45f : ((i % 5 == 0) ? 0.28f : 0.14f);
		float r = (i == 0) ? 0.40f : 0.55f;
		float g = (i == 0) ? 0.60f : 0.62f;
		float b = (i == 0) ? 0.85f : 0.72f;
		gGridVerts.push_back({ -half * step, 0.0f, p, r, g, b, a });
		gGridVerts.push_back({  half * step, 0.0f, p, r, g, b, a });
		gGridVerts.push_back({ p, 0.0f, -half * step, r, g, b, a });
		gGridVerts.push_back({ p, 0.0f,  half * step, r, g, b, a });
	}
}

static void pushPrimInstance(PrimKind kind, const float matrix[16], float sx, float sy, float sz, const float color[4])
{
	Mat4 m{};
	std::memcpy(m.m, matrix, 16 * sizeof(float));
	Mat4 ms = mat4Mul(m, mat4Scale(sx, sy, sz));
	InstanceData inst{};
	std::memcpy(inst.model, ms.m, 16 * sizeof(float));
	if (color) { inst.color[0] = color[0]; inst.color[1] = color[1]; inst.color[2] = color[2]; inst.color[3] = color[3]; }
	else       { inst.color[0] = 0.7f;     inst.color[1] = 0.75f;    inst.color[2] = 0.85f;    inst.color[3] = 1.0f; }
	gPrimBatches[kind].push_back(inst);
}

struct DrawSpan
{
	const GpuGeom* geom;
	size_t baseInst;
	size_t count;
};

static void drawPackedBatches(const std::vector<DrawSpan>& spans)
{
	if (gFrameInsts.empty() || spans.empty()) return;

	// Upload ALL primitive + mesh instances for the entire frame in ONE buffer orphan + upload
	// (eliminates per-batch Adreno GLES3 pipeline stalls from repeated glBufferSubData(0, ...))
	glBindBuffer(GL_ARRAY_BUFFER, gInstVbo);
	if (gFrameInsts.size() > gInstCap)
	{
		gInstCap = std::max(gFrameInsts.size() * 2, static_cast<size_t>(4096));
	}
	glBufferData(GL_ARRAY_BUFFER, gInstCap * sizeof(InstanceData), nullptr, GL_STREAM_DRAW);
	glBufferSubData(GL_ARRAY_BUFFER, 0, gFrameInsts.size() * sizeof(InstanceData), gFrameInsts.data());

	for (const DrawSpan& sp : spans)
	{
		if (!sp.geom || sp.geom->vao == 0 || sp.count == 0) continue;
		glBindVertexArray(sp.geom->vao);
		glBindBuffer(GL_ARRAY_BUFFER, gInstVbo);
		const size_t baseByte = sp.baseInst * sizeof(InstanceData);
		for (int c = 0; c < 4; ++c)
		{
			glVertexAttribPointer(2 + c, 4, GL_FLOAT, GL_FALSE, sizeof(InstanceData),
				reinterpret_cast<void*>(baseByte + c * 4 * sizeof(float)));
		}
		glVertexAttribPointer(6, 4, GL_FLOAT, GL_FALSE, sizeof(InstanceData),
			reinterpret_cast<void*>(baseByte + 16 * sizeof(float)));
		glDrawElementsInstanced(GL_TRIANGLES, sp.geom->indexCount, GL_UNSIGNED_INT, nullptr,
			static_cast<GLsizei>(sp.count));
	}
}

static void drawDebugVerts(GLenum mode, const std::vector<DebugVert>& verts)
{
	if (verts.empty() || gDebugVao == 0) return;
	glBindBuffer(GL_ARRAY_BUFFER, gDebugVbo);
	if (verts.size() > gDebugCap)
	{
		gDebugCap = std::max(verts.size() * 2, static_cast<size_t>(2048));
		glBufferData(GL_ARRAY_BUFFER, gDebugCap * sizeof(DebugVert), nullptr, GL_DYNAMIC_DRAW);
	}
	glBufferSubData(GL_ARRAY_BUFFER, 0, verts.size() * sizeof(DebugVert), verts.data());
	glBindVertexArray(gDebugVao);
	glDrawArrays(mode, 0, static_cast<GLsizei>(verts.size()));
}
} // namespace

// ---------------------------------------------------------------------------
// Public Renderer & Camera API
// ---------------------------------------------------------------------------
void androidGlesOnSurfaceCreated()
{
	// Destroy any stale GL handles on context recreate
	for (int i = 0; i < PRIM_COUNT; ++i) gPrimGeoms[i] = {};
	gMeshCache.clear();
	gPtrToMeshKey.clear();
	gInstVbo = 0; gInstCap = 0;
	gDebugVao = 0; gDebugVbo = 0; gDebugCap = 0;

	const char* litVS = R"(#version 300 es
precision highp float;
layout(location=0) in vec3 aPos;
layout(location=1) in vec3 aNorm;
layout(location=2) in vec4 iCol0;
layout(location=3) in vec4 iCol1;
layout(location=4) in vec4 iCol2;
layout(location=5) in vec4 iCol3;
layout(location=6) in vec4 iColor;

uniform mat4 uViewProj;
out vec3 vNormal;
out vec3 vWorldPos;
out vec4 vColor;

void main() {
    mat4 model = mat4(iCol0, iCol1, iCol2, iCol3);
    vec4 wp = model * vec4(aPos, 1.0);
    vWorldPos = wp.xyz;
    mat3 nmat = transpose(inverse(mat3(model)));
    vNormal = normalize(nmat * aNorm);
    vColor = iColor;
    gl_Position = uViewProj * wp;
}
)";

	const char* litFS = R"(#version 300 es
precision highp float;
in vec3 vNormal;
in vec3 vWorldPos;
in vec4 vColor;
uniform vec3 uCamPos;
out vec4 fragColor;

void main() {
    vec3 N = length(vNormal) > 0.05 ? normalize(vNormal) : normalize(cross(dFdx(vWorldPos), dFdy(vWorldPos)));
    if (!gl_FrontFacing) N = -N;
    vec3 base = max(vColor.rgb, vec3(0.16, 0.20, 0.27));
    vec3 L1 = normalize(vec3(0.45, 0.85, 0.35));
    vec3 L2 = normalize(vec3(-0.6, 0.3, -0.5));
    vec3 V = normalize(uCamPos - vWorldPos);
    vec3 H = normalize(L1 + V);
    float diff1 = max(dot(N, L1), 0.0);
    float diff2 = max(dot(N, L2), 0.0) * 0.32;
    float hemi = 0.30 + 0.16 * (N.y * 0.5 + 0.5);
    float spec = pow(max(dot(N, H), 0.0), 28.0) * 0.20;
    vec3 col = base * (hemi + diff1 * 0.66 + diff2) + vec3(spec);
    fragColor = vec4(col, 1.0);
}
)";

	const char* dbgVS = R"(#version 300 es
precision highp float;
layout(location=0) in vec3 aPos;
layout(location=1) in vec4 aCol;
uniform mat4 uViewProj;
out vec4 vCol;
void main() {
    vCol = aCol;
    gl_Position = uViewProj * vec4(aPos, 1.0);
    gl_PointSize = 6.0;
}
)";

	const char* dbgFS = R"(#version 300 es
precision highp float;
in vec4 vCol;
out vec4 fragColor;
void main() {
    fragColor = vCol;
}
)";

	gLitProg = linkProgram(litVS, litFS);
	gLitUViewProj = glGetUniformLocation(gLitProg, "uViewProj");
	gLitUCamPos = glGetUniformLocation(gLitProg, "uCamPos");

	gDebugProg = linkProgram(dbgVS, dbgFS);
	gDbgUViewProj = glGetUniformLocation(gDebugProg, "uViewProj");

	glGenBuffers(1, &gInstVbo);
	gInstCap = 4096;
	glBindBuffer(GL_ARRAY_BUFFER, gInstVbo);
	glBufferData(GL_ARRAY_BUFFER, gInstCap * sizeof(InstanceData), nullptr, GL_DYNAMIC_DRAW);

	gPrimGeoms[PRIM_BOX]      = createUnitBox();
	gPrimGeoms[PRIM_SPHERE]   = createUnitSphere();
	gPrimGeoms[PRIM_CYLINDER] = createUnitCylinder();
	gPrimGeoms[PRIM_CONE]     = createUnitCone();
	gPrimGeoms[PRIM_PLANE]    = createUnitPlane();
	gPrimGeoms[PRIM_WEDGE]    = createUnitWedge();
	gPrimGeoms[PRIM_CIRCLE]   = createUnitCircle();

	glGenVertexArrays(1, &gDebugVao);
	glBindVertexArray(gDebugVao);
	glGenBuffers(1, &gDebugVbo);
	gDebugCap = 4096;
	glBindBuffer(GL_ARRAY_BUFFER, gDebugVbo);
	glBufferData(GL_ARRAY_BUFFER, gDebugCap * sizeof(DebugVert), nullptr, GL_DYNAMIC_DRAW);
	glEnableVertexAttribArray(0);
	glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, sizeof(DebugVert), reinterpret_cast<void*>(0));
	glEnableVertexAttribArray(1);
	glVertexAttribPointer(1, 4, GL_FLOAT, GL_FALSE, sizeof(DebugVert), reinterpret_cast<void*>(3 * sizeof(float)));
	glBindVertexArray(0);

	buildGridVerts();

	glEnable(GL_DEPTH_TEST);
	glDepthFunc(GL_LEQUAL);
	glClearColor(0.055f, 0.082f, 0.145f, 1.0f);
	LOGI("GLES3 renderer initialized");
}

void androidGlesOnSurfaceChanged(int width, int height)
{
	gViewW = std::max(1, width);
	gViewH = std::max(1, height);
	glViewport(0, 0, gViewW, gViewH);
}

void androidGlesBeginFrame()
{
	for (int i = 0; i < PRIM_COUNT; ++i)
		gPrimBatches[i].clear();
	for (auto& kv : gMeshBatches)
		kv.second.clear();
	gLineVerts.clear();
	gPointVerts.clear();
}

void androidGlesEndFrame(const std::vector<AndroidBlastFx>& blasts, double nowSec)
{
	glViewport(0, 0, gViewW, gViewH);
	glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);

	const float aspect = static_cast<float>(gViewW) / static_cast<float>(std::max(1, gViewH));
	Mat4 proj = mat4Perspective(45.0f, aspect, 0.2f, 1500.0f);
	Mat4 view = buildViewMatrix(gCam);
	gViewProj = mat4Mul(proj, view);

	// 1. Draw instanced lit 3D primitives & meshes via single packed VBO upload
	glEnable(GL_DEPTH_TEST);
	glDisable(GL_BLEND);
	glUseProgram(gLitProg);
	glUniformMatrix4fv(gLitUViewProj, 1, GL_FALSE, gViewProj.m);
	glUniform3f(gLitUCamPos, gCam.posX, gCam.posY, gCam.posZ);

	gFrameInsts.clear();
	std::vector<DrawSpan> spans;
	spans.reserve(PRIM_COUNT + gMeshBatches.size());

	for (int i = 0; i < PRIM_COUNT; ++i)
	{
		if (gPrimBatches[i].empty()) continue;
		spans.push_back({ &gPrimGeoms[i], gFrameInsts.size(), gPrimBatches[i].size() });
		gFrameInsts.insert(gFrameInsts.end(), gPrimBatches[i].begin(), gPrimBatches[i].end());
	}
	for (const auto& kv : gMeshBatches)
	{
		if (kv.second.empty()) continue;
		auto it = gMeshCache.find(kv.first);
		if (it == gMeshCache.end()) continue;
		spans.push_back({ &it->second, gFrameInsts.size(), kv.second.size() });
		gFrameInsts.insert(gFrameInsts.end(), kv.second.begin(), kv.second.end());
	}
	drawPackedBatches(spans);

	// 2. Draw ground grid + debug lines/points + 3D expanding shockwave rings
	glEnable(GL_BLEND);
	glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
	glUseProgram(gDebugProg);
	glUniformMatrix4fv(gDbgUViewProj, 1, GL_FALSE, gViewProj.m);

	if (gShowGrid)
		drawDebugVerts(GL_LINES, gGridVerts);

	// Append active 3D shockwave rings to line buffer
	for (const AndroidBlastFx& fx : blasts)
	{
		const double elapsed = nowSec - fx.startSec;
		if (elapsed < 0.0 || elapsed >= fx.durSec) continue;
		const float t = static_cast<float>(elapsed / fx.durSec);
		const float easeOut = 1.0f - (1.0f - t) * (1.0f - t);
		const float curR = fx.radius * (0.15f + 0.85f * easeOut);
		const float alpha = (1.0f - t) * 0.95f;
		const float rCol = 1.0f;
		const float gCol = (fx.charge > 0.75f) ? (0.35f * (1.0f - t)) : (0.65f * (1.0f - t * 0.5f));
		const float bCol = 0.14f;
		const int kSegs = 36;
		for (int s = 0; s < kSegs; ++s)
		{
			const float a0 = (2.0f * kPi * s) / kSegs;
			const float a1 = (2.0f * kPi * (s + 1)) / kSegs;
			const float c0 = std::cos(a0) * curR, s0 = std::sin(a0) * curR;
			const float c1 = std::cos(a1) * curR, s1 = std::sin(a1) * curR;
			// XZ ring
			gLineVerts.push_back({ fx.x + c0, fx.y, fx.z + s0, rCol, gCol, bCol, alpha });
			gLineVerts.push_back({ fx.x + c1, fx.y, fx.z + s1, rCol, gCol, bCol, alpha });
			// XY ring
			gLineVerts.push_back({ fx.x + c0, fx.y + s0, fx.z, rCol, gCol + 0.15f, 0.25f, alpha * 0.75f });
			gLineVerts.push_back({ fx.x + c1, fx.y + s1, fx.z, rCol, gCol + 0.15f, 0.25f, alpha * 0.75f });
			// YZ ring
			gLineVerts.push_back({ fx.x, fx.y + s0, fx.z + c0, rCol, gCol + 0.15f, 0.25f, alpha * 0.75f });
			gLineVerts.push_back({ fx.x, fx.y + s1, fx.z + c1, rCol, gCol + 0.15f, 0.25f, alpha * 0.75f });
		}
	}

	if (!gLineVerts.empty())
		drawDebugVerts(GL_LINES, gLineVerts);
	if (!gPointVerts.empty())
		drawDebugVerts(GL_POINTS, gPointVerts);

	glBindVertexArray(0);
	glDisable(GL_BLEND);
}

AndroidCamState& androidGlesGetCam() { return gCam; }

void androidGlesSetLocation(float zoom, float azimuth, float elevation, float dx, float dy, bool saveAsDefault)
{
	gCam.refZoom = zoom;
	gCam.azimuth = azimuth;
	gCam.elevation = elevation;
	if (saveAsDefault)
	{
		gCam.defZoom = zoom;
		gCam.defAz = azimuth;
		gCam.defEl = elevation;
		gCam.defDx = dx;
		gCam.defDy = dy;
	}
	float right[3], up[3], fwd[3];
	computeCamBasis(gCam, right, up, fwd);
	gCam.posX = right[0] * dx + up[0] * dy - fwd[0] * zoom;
	gCam.posY = right[1] * dx + up[1] * dy - fwd[1] * zoom;
	gCam.posZ = right[2] * dx + up[2] * dy - fwd[2] * zoom;
	gCam.flySpeed = std::max(12.0f, std::min(120.0f, std::fabs(zoom) * 0.65f));
}

void androidGlesResetCameraToDefault()
{
	androidGlesSetLocation(gCam.defZoom, gCam.defAz, gCam.defEl, gCam.defDx, gCam.defDy, false);
}

void androidGlesCameraLook(float dxPx, float dyPx)
{
	gCam.azimuth -= dxPx * 0.22f;
	gCam.elevation = std::max(-89.0f, std::min(89.0f, gCam.elevation + dyPx * 0.22f));
}

void androidGlesCameraFly(float fwdIn, float rightIn, float upIn, float dtSec)
{
	if (dtSec <= 0.0f) return;
	if (dtSec > 0.08f) dtSec = 0.08f;
	float right[3], up[3], fwd[3];
	computeCamBasis(gCam, right, up, fwd);
	float vx = fwd[0] * fwdIn + right[0] * rightIn;
	float vy = fwd[1] * fwdIn + right[1] * rightIn + upIn;
	float vz = fwd[2] * fwdIn + right[2] * rightIn;
	const float len = std::sqrt(vx*vx + vy*vy + vz*vz);
	if (len > 1e-5f)
	{
		const float mag = std::min(1.0f, len) * gCam.flySpeed * dtSec;
		const float scale = mag / len;
		gCam.posX += vx * scale;
		gCam.posY += vy * scale;
		gCam.posZ += vz * scale;
	}
}

void androidGlesCameraZoom(float delta)
{
	float right[3], up[3], fwd[3];
	computeCamBasis(gCam, right, up, fwd);
	const float dolly = delta * std::max(2.0f, gCam.flySpeed * 0.35f);
	gCam.posX += fwd[0] * dolly;
	gCam.posY += fwd[1] * dolly;
	gCam.posZ += fwd[2] * dolly;
}

void androidGlesSetShowGrid(bool show) { gShowGrid = show; }

bool androidGlesUnprojectRay(float screenX, float screenY, float outOrigin[3], float outDir[3])
{
	float invVP[16];
	if (!invertMat4(gViewProj.m, invVP))
		return false;

	const float ndcX = (2.0f * screenX) / static_cast<float>(std::max(1, gViewW)) - 1.0f;
	const float ndcY = 1.0f - (2.0f * screenY) / static_cast<float>(std::max(1, gViewH));

	auto mulClip = [&](float x, float y, float z, float out[3]) -> bool {
		float rx = invVP[0]*x + invVP[4]*y + invVP[8]*z + invVP[12];
		float ry = invVP[1]*x + invVP[5]*y + invVP[9]*z + invVP[13];
		float rz = invVP[2]*x + invVP[6]*y + invVP[10]*z + invVP[14];
		float rw = invVP[3]*x + invVP[7]*y + invVP[11]*z + invVP[15];
		if (std::fabs(rw) < 1e-6f) return false;
		out[0] = rx / rw; out[1] = ry / rw; out[2] = rz / rw;
		return true;
	};

	float pNear[3], pFar[3];
	if (!mulClip(ndcX, ndcY, -1.0f, pNear) || !mulClip(ndcX, ndcY, 1.0f, pFar))
		return false;

	outOrigin[0] = pNear[0]; outOrigin[1] = pNear[1]; outOrigin[2] = pNear[2];
	float dx = pFar[0] - pNear[0], dy = pFar[1] - pNear[1], dz = pFar[2] - pNear[2];
	float len = std::sqrt(dx*dx + dy*dy + dz*dz);
	if (len < 1e-6f) return false;
	outDir[0] = dx / len; outDir[1] = dy / len; outDir[2] = dz / len;
	return true;
}

void androidGlesClearMeshCache()
{
	for (auto& kv : gMeshCache)
		destroyGeom(kv.second);
	gMeshCache.clear();
	gMeshBatches.clear();
	gPtrToMeshKey.clear();
}

// ---------------------------------------------------------------------------
// fw.h Implementation backed by OpenGL ES 3.0 Instanced Renderer
// ---------------------------------------------------------------------------
void fwInit(void) {}
void fwSimulationLoop(void) {}
void fwStartTimer(void) {}
void fwStopTimer(void) {}
void fwStepTimer(float) {}
bool fwIsTimerStopped(void) { return false; }
void fwUpdateFunc(fwUpdateCallback) {}
void fwRenderFunc(fwRenderCallback) {}
void fwKeyboardFunc(fwKeyboardCallback) {}
void fwMouseFunc(fwMouseCallback) {}
void fwEnableGrid(bool bEnable) { gShowGrid = bEnable; }
void fwSetViewSpeed(float) {}
void fwSetViewLocation(float zoom, float azimuth, float elevation, float dx, float dy)
{
	androidGlesSetLocation(zoom, azimuth, elevation, dx, dy, true);
}
void fwDrawText(int, int, const float[4], const char*, ...) {}

void fwDrawPoint(const float color[4], const float* position)
{
	if (!position) return;
	const float r = color ? color[0] : 1.0f, g = color ? color[1] : 1.0f, b = color ? color[2] : 0.0f;
	gPointVerts.push_back({ position[0], position[1], position[2], r, g, b, 1.0f });
}

void fwDrawLine(const float color[4], const float* origin, const float* end)
{
	if (!origin || !end) return;
	const float r = color ? color[0] : 1.0f, g = color ? color[1] : 1.0f, b = color ? color[2] : 0.0f;
	gLineVerts.push_back({ origin[0], origin[1], origin[2], r, g, b, 1.0f });
	gLineVerts.push_back({ end[0], end[1], end[2], r, g, b, 1.0f });
}

void fwDrawPlane(const float matrix[16], const float color[4], float extent)
{
	pushPrimInstance(PRIM_PLANE, matrix, extent, 1.0f, extent, color);
}

void fwDrawBox(const float matrix[16], const float color[4], float ex, float ey, float ez)
{
	// Unit box spans [-0.5, +0.5]^3; PhysicsTests passes half-extents (ex, ey, ez)
	pushPrimInstance(PRIM_BOX, matrix, 2.0f * ex, 2.0f * ey, 2.0f * ez, color);
}

void fwDrawSphere(const float matrix[16], const float color[4], float radius)
{
	pushPrimInstance(PRIM_SPHERE, matrix, radius, radius, radius, color);
}

void fwDrawCapsule(const float matrix[16], const float color[4], float radius, float height)
{
	pushPrimInstance(PRIM_CYLINDER, matrix, radius, height, radius, color);
	Mat4 m{};
	std::memcpy(m.m, matrix, 16 * sizeof(float));
	Mat4 topM = mat4Mul(m, mat4Translate(0.0f,  0.5f * height, 0.0f));
	Mat4 botM = mat4Mul(m, mat4Translate(0.0f, -0.5f * height, 0.0f));
	pushPrimInstance(PRIM_SPHERE, topM.m, radius, radius, radius, color);
	pushPrimInstance(PRIM_SPHERE, botM.m, radius, radius, radius, color);
}

void fwDrawCylinder(const float matrix[16], const float color[4], float radius, float height)
{
	pushPrimInstance(PRIM_CYLINDER, matrix, radius, height, radius, color);
}

void fwDrawCone(const float matrix[16], const float color[4], float radius, float height)
{
	pushPrimInstance(PRIM_CONE, matrix, radius, height, radius, color);
}

void fwDrawCircle(const float matrix[16], const float color[4], float radius)
{
	pushPrimInstance(PRIM_CIRCLE, matrix, radius, 1.0f, radius, color);
}

void fwDrawWedge(const float matrix[16], const float color[4], float width, float breadth, float height)
{
	pushPrimInstance(PRIM_WEDGE, matrix, width, height, breadth, color);
}

void fwDrawMesh(const float matrix[16], const float color[4], int vertex_count, const float* vertices, const float* normals, int index_count, const unsigned int* indices)
{
	if (!vertices || !indices || vertex_count <= 0 || index_count <= 0) return;
	const float sFirst = vertices[0];
	const float sLast = vertices[(vertex_count - 1) * 3 + 2];
	MeshKey key{};
	auto pit = gPtrToMeshKey.find(vertices);
	if (pit != gPtrToMeshKey.end() &&
		pit->second.indices == indices &&
		pit->second.vCount == vertex_count &&
		pit->second.iCount == index_count &&
		pit->second.sentinelFirst == sFirst &&
		pit->second.sentinelLast == sLast)
	{
		key = pit->second.key;
	}
	else
	{
		uint64_t h = fnv1a64(vertices, static_cast<size_t>(vertex_count) * 3 * sizeof(float));
		h = fnv1a64(indices, static_cast<size_t>(index_count) * sizeof(unsigned int), h);
		key = MeshKey{ h, vertex_count, index_count };
		gPtrToMeshKey[vertices] = PtrMeshEntry{ indices, vertex_count, index_count, sFirst, sLast, key };
	}
	if (gMeshCache.find(key) == gMeshCache.end())
	{
		std::vector<float> interleaved;
		interleaved.reserve(static_cast<size_t>(vertex_count) * 6);
		for (int i = 0; i < vertex_count; ++i)
		{
			interleaved.push_back(vertices[i * 3 + 0]);
			interleaved.push_back(vertices[i * 3 + 1]);
			interleaved.push_back(vertices[i * 3 + 2]);
			if (normals)
			{
				interleaved.push_back(normals[i * 3 + 0]);
				interleaved.push_back(normals[i * 3 + 1]);
				interleaved.push_back(normals[i * 3 + 2]);
			}
			else
			{
				interleaved.push_back(0.0f);
				interleaved.push_back(0.0f);
				interleaved.push_back(0.0f);
			}
		}
		std::vector<uint32_t> idx(indices, indices + index_count);
		gMeshCache[key] = uploadGeom(interleaved, idx);
	}
	InstanceData inst{};
	std::memcpy(inst.model, matrix, 16 * sizeof(float));
	if (color) { inst.color[0] = color[0]; inst.color[1] = color[1]; inst.color[2] = color[2]; inst.color[3] = color[3]; }
	else       { inst.color[0] = 0.7f;     inst.color[1] = 0.75f;    inst.color[2] = 0.85f;    inst.color[3] = 1.0f; }
	gMeshBatches[key].push_back(inst);
}

void fwMatrixZero(float out[16]) { std::memset(out, 0, 16 * sizeof(float)); }
void fwMatrixIdentity(float out[16]) { std::memset(out, 0, 16 * sizeof(float)); out[0] = out[5] = out[10] = out[15] = 1.0f; }
void fwMatrixLoad(float out[16], const float m[16]) { std::memcpy(out, m, 16 * sizeof(float)); }
void fwMatrixMult(float out[16], const float m1[16], const float m2[16])
{
	Mat4 a{}, b{};
	std::memcpy(a.m, m1, 16 * sizeof(float));
	std::memcpy(b.m, m2, 16 * sizeof(float));
	Mat4 r = mat4Mul(a, b);
	std::memcpy(out, r.m, 16 * sizeof(float));
}
void fwMatrixScale(float out[16], const float m[16], float sx, float sy, float sz)
{
	Mat4 a{}; std::memcpy(a.m, m, 16 * sizeof(float));
	Mat4 r = mat4Mul(a, mat4Scale(sx, sy, sz));
	std::memcpy(out, r.m, 16 * sizeof(float));
}
void fwMatrixTranslate(float out[16], const float m[16], float x, float y, float z)
{
	Mat4 a{}; std::memcpy(a.m, m, 16 * sizeof(float));
	Mat4 r = mat4Mul(a, mat4Translate(x, y, z));
	std::memcpy(out, r.m, 16 * sizeof(float));
}
void fwMatrixRotateX(float out[16], const float m[16], float deg)
{
	Mat4 a{}; std::memcpy(a.m, m, 16 * sizeof(float));
	Mat4 r = mat4Mul(a, mat4RotX(deg));
	std::memcpy(out, r.m, 16 * sizeof(float));
}
void fwMatrixRotateY(float out[16], const float m[16], float deg)
{
	Mat4 a{}; std::memcpy(a.m, m, 16 * sizeof(float));
	Mat4 r = mat4Mul(a, mat4RotY(deg));
	std::memcpy(out, r.m, 16 * sizeof(float));
}
void fwMatrixRotateZ(float out[16], const float m[16], float deg)
{
	const float c = std::cos(deg * kDegToRad), s = std::sin(deg * kDegToRad);
	Mat4 rz = mat4Identity();
	rz.m[0] = c; rz.m[1] = s; rz.m[4] = -s; rz.m[5] = c;
	Mat4 a{}; std::memcpy(a.m, m, 16 * sizeof(float));
	Mat4 r = mat4Mul(a, rz);
	std::memcpy(out, r.m, 16 * sizeof(float));
}
void fwMatrixRotate(float out[16], const float m[16], float deg, float x, float y, float z)
{
	float l = std::sqrt(x*x + y*y + z*z);
	if (l > 1e-6f) { x /= l; y /= l; z /= l; }
	const float c = std::cos(deg * kDegToRad), s = std::sin(deg * kDegToRad), t = 1.0f - c;
	Mat4 rot = mat4Identity();
	rot.m[0] = t*x*x + c;     rot.m[4] = t*x*y - s*z;   rot.m[8]  = t*x*z + s*y;
	rot.m[1] = t*x*y + s*z;   rot.m[5] = t*y*y + c;     rot.m[9]  = t*y*z - s*x;
	rot.m[2] = t*x*z - s*y;   rot.m[6] = t*y*z + s*x;   rot.m[10] = t*z*z + c;
	Mat4 a{}; std::memcpy(a.m, m, 16 * sizeof(float));
	Mat4 r = mat4Mul(a, rot);
	std::memcpy(out, r.m, 16 * sizeof(float));
}
