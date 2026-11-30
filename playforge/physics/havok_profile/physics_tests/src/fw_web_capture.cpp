#include "fw_web_capture.h"
#include <fw.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <unordered_map>

namespace
{
static WebFrameCapture gCapture;
static WebCameraView gCamera;
static uint32_t gNextMeshId = 1;
static std::vector<WebMeshAsset> gPendingMeshes;

struct MeshHashKey
{
	uint64_t hash;
	uint32_t vCount;
	uint32_t iCount;
	bool operator==(const MeshHashKey& o) const
	{
		return hash == o.hash && vCount == o.vCount && iCount == o.iCount;
	}
};

struct MeshHashKeyHasher
{
	size_t operator()(const MeshHashKey& k) const
	{
		return static_cast<size_t>(k.hash ^ (uint64_t(k.vCount) << 32) ^ uint64_t(k.iCount));
	}
};

struct MeshPtrKey
{
	const float* verts;
	const unsigned int* indices;
	int vCount;
	int iCount;
	bool operator==(const MeshPtrKey& o) const
	{
		return verts == o.verts && indices == o.indices && vCount == o.vCount && iCount == o.iCount;
	}
};

struct MeshPtrKeyHasher
{
	size_t operator()(const MeshPtrKey& k) const
	{
		uintptr_t a = reinterpret_cast<uintptr_t>(k.verts);
		uintptr_t b = reinterpret_cast<uintptr_t>(k.indices);
		return static_cast<size_t>(a ^ (b * 11400714819323198485ull) ^ (size_t(k.vCount) << 16) ^ size_t(k.iCount));
	}
};

static std::unordered_map<MeshPtrKey, uint32_t, MeshPtrKeyHasher> gPtrToMeshId;
static std::unordered_map<MeshHashKey, uint32_t, MeshHashKeyHasher> gHashToMeshId;

static constexpr size_t kMaxLinesPerFrame = 4096;
static constexpr size_t kMaxPointsPerFrame = 24000;
static size_t gLineSeenCount = 0;
static size_t gPointSeenCount = 0;

static inline uint32_t packColor(const float color[4])
{
	static const float kFallback[4] = { 0.72f, 0.75f, 0.80f, 1.0f };
	const float* c = color ? color : kFallback;
	auto clampByte = [](float v) -> uint32_t {
		if (!std::isfinite(v)) return 180u;
		float clamped = std::max(0.0f, std::min(1.0f, v));
		return static_cast<uint32_t>(clamped * 255.0f + 0.5f);
	};
	return clampByte(c[0]) | (clampByte(c[1]) << 8) | (clampByte(c[2]) << 16) | (clampByte(c[3]) << 24);
}

static inline void extractTransform(
	const float m[16],
	float& px, float& py, float& pz,
	float& qx, float& qy, float& qz, float& qw,
	float& sx, float& sy, float& sz)
{
	if (!m)
	{
		px = py = pz = 0.0f;
		qx = qy = qz = 0.0f; qw = 1.0f;
		sx = sy = sz = 1.0f;
		return;
	}

	px = m[12];
	py = m[13];
	pz = m[14];

	// Column vectors of upper 3x3 (column-major OpenGL matrix)
	float c0x = m[0], c0y = m[1], c0z = m[2];
	float c1x = m[4], c1y = m[5], c1z = m[6];
	float c2x = m[8], c2y = m[9], c2z = m[10];

	sx = std::sqrt(c0x * c0x + c0y * c0y + c0z * c0z);
	sy = std::sqrt(c1x * c1x + c1y * c1y + c1z * c1z);
	sz = std::sqrt(c2x * c2x + c2y * c2y + c2z * c2z);
	if (sx < 1e-6f) sx = 1.0f;
	if (sy < 1e-6f) sy = 1.0f;
	if (sz < 1e-6f) sz = 1.0f;

	float m00 = c0x / sx, m10 = c0y / sx, m20 = c0z / sx;
	float m01 = c1x / sy, m11 = c1y / sy, m21 = c1z / sy;
	float m02 = c2x / sz, m12 = c2y / sz, m22 = c2z / sz;

	const float trace = m00 + m11 + m22;
	if (trace > 0.0f)
	{
		const float s = 2.0f * std::sqrt(trace + 1.0f);
		qw = 0.25f * s;
		qx = (m21 - m12) / s;
		qy = (m02 - m20) / s;
		qz = (m10 - m01) / s;
	}
	else if (m00 > m11 && m00 > m22)
	{
		const float s = 2.0f * std::sqrt(std::max(1e-8f, 1.0f + m00 - m11 - m22));
		qw = (m21 - m12) / s;
		qx = 0.25f * s;
		qy = (m01 + m10) / s;
		qz = (m02 + m20) / s;
	}
	else if (m11 > m22)
	{
		const float s = 2.0f * std::sqrt(std::max(1e-8f, 1.0f + m11 - m00 - m22));
		qw = (m02 - m20) / s;
		qx = (m01 + m10) / s;
		qy = 0.25f * s;
		qz = (m12 + m21) / s;
	}
	else
	{
		const float s = 2.0f * std::sqrt(std::max(1e-8f, 1.0f + m22 - m00 - m11));
		qw = (m10 - m01) / s;
		qx = (m02 + m20) / s;
		qy = (m12 + m21) / s;
		qz = 0.25f * s;
	}

	const float qlen = std::sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
	if (qlen > 1e-6f)
	{
		const float inv = 1.0f / qlen;
		qx *= inv; qy *= inv; qz *= inv; qw *= inv;
	}
	else
	{
		qx = qy = qz = 0.0f; qw = 1.0f;
	}
}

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

static uint32_t getOrRegisterMesh(int vCount, const float* vertices, const float* normals, int iCount, const unsigned int* indices)
{
	if (!vertices || !indices || vCount <= 0 || iCount <= 0)
		return 0;

	MeshPtrKey ptrKey{ vertices, indices, vCount, iCount };
	auto pit = gPtrToMeshId.find(ptrKey);
	if (pit != gPtrToMeshId.end())
		return pit->second;

	uint64_t h = fnv1a64(vertices, static_cast<size_t>(vCount) * 3 * sizeof(float));
	h = fnv1a64(indices, static_cast<size_t>(iCount) * sizeof(unsigned int), h);
	MeshHashKey hk{ h, static_cast<uint32_t>(vCount), static_cast<uint32_t>(iCount) };
	auto hit = gHashToMeshId.find(hk);
	if (hit != gHashToMeshId.end())
	{
		gPtrToMeshId[ptrKey] = hit->second;
		return hit->second;
	}

	uint32_t id = gNextMeshId++;
	gHashToMeshId[hk] = id;
	gPtrToMeshId[ptrKey] = id;

	WebMeshAsset asset;
	asset.meshId = id;
	asset.vCount = static_cast<uint32_t>(vCount);
	asset.iCount = static_cast<uint32_t>(iCount);
	asset.vertices.assign(vertices, vertices + static_cast<size_t>(vCount) * 3);
	asset.indices.assign(indices, indices + static_cast<size_t>(iCount));

	if (normals)
	{
		asset.normals.assign(normals, normals + static_cast<size_t>(vCount) * 3);
	}
	else
	{
		asset.normals.assign(static_cast<size_t>(vCount) * 3, 0.0f);
		for (int i = 0; i + 2 < iCount; i += 3)
		{
			uint32_t a = indices[i], b = indices[i + 1], c = indices[i + 2];
			if (a < asset.vCount && b < asset.vCount && c < asset.vCount)
			{
				const float* va = &vertices[a * 3];
				const float* vb = &vertices[b * 3];
				const float* vc = &vertices[c * 3];
				float e1x = vb[0] - va[0], e1y = vb[1] - va[1], e1z = vb[2] - va[2];
				float e2x = vc[0] - va[0], e2y = vc[1] - va[1], e2z = vc[2] - va[2];
				float nx = e1y * e2z - e1z * e2y;
				float ny = e1z * e2x - e1x * e2z;
				float nz = e1x * e2y - e1y * e2x;
				for (uint32_t idx : { a, b, c })
				{
					asset.normals[idx * 3 + 0] += nx;
					asset.normals[idx * 3 + 1] += ny;
					asset.normals[idx * 3 + 2] += nz;
				}
			}
		}
		for (uint32_t v = 0; v < asset.vCount; ++v)
		{
			float& nx = asset.normals[v * 3 + 0];
			float& ny = asset.normals[v * 3 + 1];
			float& nz = asset.normals[v * 3 + 2];
			float len = std::sqrt(nx * nx + ny * ny + nz * nz);
			if (len > 1e-6f) { nx /= len; ny /= len; nz /= len; }
			else { nx = 0.0f; ny = 1.0f; nz = 0.0f; }
		}
	}

	gPendingMeshes.push_back(std::move(asset));
	return id;
}

static inline void emitPrim(const float matrix[16], const float color[4], WebPrimType type, float dx, float dy, float dz)
{
	WebPrimInst inst{};
	float sx, sy, sz;
	extractTransform(matrix, inst.px, inst.py, inst.pz, inst.qx, inst.qy, inst.qz, inst.qw, sx, sy, sz);
	inst.dx = dx * sx;
	inst.dy = dy * sy;
	inst.dz = dz * sz;
	inst.rgba = packColor(color);
	inst.primType = static_cast<uint32_t>(type);
	gCapture.prims.push_back(inst);
}
} // namespace

// ---------------------------------------------------------------------------
// Capture Control API
// ---------------------------------------------------------------------------
void fwWebResetDemoCaches()
{
	gPtrToMeshId.clear();
	gHashToMeshId.clear();
	gPendingMeshes.clear();
	gNextMeshId = 1;
	gCapture.clear();
}

void fwWebResetCamera()
{
	gCamera = WebCameraView{};
}

WebCameraView fwWebGetCamera()
{
	return gCamera;
}

void fwWebBeginCapture()
{
	gCapture.clear();
	gLineSeenCount = 0;
	gPointSeenCount = 0;
}

const WebFrameCapture& fwWebGetCapture()
{
	return gCapture;
}

std::vector<WebMeshAsset> fwWebTakePendingMeshes()
{
	std::vector<WebMeshAsset> out;
	out.swap(gPendingMeshes);
	return out;
}

// ---------------------------------------------------------------------------
// Headless fw.h implementation (replaces Lib_Framework OpenGL / Win32)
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

void fwEnableGrid(bool) {}
void fwSetViewSpeed(float) {}

void fwSetViewLocation(float zoom, float azimuth, float elevation, float dx, float dy)
{
	gCamera.zoom = zoom;
	gCamera.azimuth = azimuth;
	gCamera.elevation = elevation;
	gCamera.dx = dx;
	gCamera.dy = dy;
	gCamera.valid = true;
}

void fwDrawText(int, int, const float[4], const char*, ...) {}

void fwDrawPoint(const float color[4], const float* position)
{
	if (!position) return;
	WebPointVert pt{ position[0], position[1], position[2], packColor(color) };
	if (gCapture.points.size() < kMaxPointsPerFrame)
	{
		gCapture.points.push_back(pt);
	}
	else
	{
		// Keep latest points if a raycast demo accumulates across frames
		gCapture.points[gPointSeenCount % kMaxPointsPerFrame] = pt;
	}
	gPointSeenCount++;
}

void fwDrawLine(const float color[4], const float* origin, const float* end)
{
	if (!origin || !end) return;
	WebLineSeg seg{ origin[0], origin[1], origin[2], end[0], end[1], end[2], packColor(color) };
	if (gCapture.lines.size() < kMaxLinesPerFrame)
	{
		gCapture.lines.push_back(seg);
	}
	else
	{
		// Overwrite oldest when an original raycast demo never clears mRays
		gCapture.lines[gLineSeenCount % kMaxLinesPerFrame] = seg;
	}
	gLineSeenCount++;
}

void fwDrawPlane(const float matrix[16], const float color[4], float extent)
{
	emitPrim(matrix, color, WEB_PRIM_PLANE, extent, 1.0f, extent);
}

void fwDrawBox(const float matrix[16], const float color[4], float ex, float ey, float ez)
{
	emitPrim(matrix, color, WEB_PRIM_BOX, ex, ey, ez);
}

void fwDrawSphere(const float matrix[16], const float color[4], float radius)
{
	// Particle systems emit 0.01f spheres: stream as crisp points (3x smaller & clearly visible!)
	if (radius <= 0.025f && matrix)
	{
		const float pos[3] = { matrix[12], matrix[13], matrix[14] };
		fwDrawPoint(color, pos);
		return;
	}
	emitPrim(matrix, color, WEB_PRIM_SPHERE, radius, radius, radius);
}

void fwDrawCapsule(const float matrix[16], const float color[4], float radius, float height)
{
	// Note: capsule dims are (radius, cylinderHeight, 0) - shader applies radial & cap offset
	WebPrimInst inst{};
	float sx, sy, sz;
	extractTransform(matrix, inst.px, inst.py, inst.pz, inst.qx, inst.qy, inst.qz, inst.qw, sx, sy, sz);
	inst.dx = radius * sx;
	inst.dy = height * sy;
	inst.dz = radius * sz;
	inst.rgba = packColor(color);
	inst.primType = static_cast<uint32_t>(WEB_PRIM_CAPSULE);
	gCapture.prims.push_back(inst);
}

void fwDrawCylinder(const float matrix[16], const float color[4], float radius, float height)
{
	emitPrim(matrix, color, WEB_PRIM_CYLINDER, radius, height, radius);
}

void fwDrawCone(const float matrix[16], const float color[4], float radius, float height)
{
	emitPrim(matrix, color, WEB_PRIM_CONE, radius, height, radius);
}

void fwDrawWedge(const float matrix[16], const float color[4], float width, float breadth, float height)
{
	// Match fwRender.cpp: glScalef(width, height, breadth)
	emitPrim(matrix, color, WEB_PRIM_WEDGE, width, height, breadth);
}

void fwDrawCircle(const float matrix[16], const float color[4], float radius)
{
	emitPrim(matrix, color, WEB_PRIM_CIRCLE, radius, 1.0f, radius);
}

void fwDrawMesh(
	const float matrix[16],
	const float color[4],
	int vertex_count,
	const float* vertices,
	const float* normals,
	int index_count,
	const unsigned int* indices)
{
	uint32_t meshId = getOrRegisterMesh(vertex_count, vertices, normals, index_count, indices);
	if (meshId == 0)
		return;

	WebMeshInst inst{};
	float sx, sy, sz;
	extractTransform(matrix, inst.px, inst.py, inst.pz, inst.qx, inst.qy, inst.qz, inst.qw, sx, sy, sz);
	inst.meshId = meshId;
	inst.rgba = packColor(color);
	gCapture.meshInsts.push_back(inst);
}
