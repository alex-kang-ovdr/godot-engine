#pragma once

#include <cstdint>
#include <vector>

enum WebPrimType : uint32_t
{
	WEB_PRIM_BOX = 0,
	WEB_PRIM_SPHERE = 1,
	WEB_PRIM_CAPSULE = 2,
	WEB_PRIM_CYLINDER = 3,
	WEB_PRIM_CONE = 4,
	WEB_PRIM_WEDGE = 5,
	WEB_PRIM_PLANE = 6,
	WEB_PRIM_CIRCLE = 7,
};

#pragma pack(push, 1)
struct WebPrimInst
{
	float px, py, pz;
	float qx, qy, qz, qw;
	float dx, dy, dz;
	uint32_t rgba;
	uint32_t primType;
};

struct WebMeshInst
{
	float px, py, pz;
	float qx, qy, qz, qw;
	uint32_t meshId;
	uint32_t rgba;
};

struct WebLineSeg
{
	float x0, y0, z0;
	float x1, y1, z1;
	uint32_t rgba;
};

struct WebPointVert
{
	float x, y, z;
	uint32_t rgba;
};
#pragma pack(pop)

static_assert(sizeof(WebPrimInst) == 48, "WebPrimInst must be 48 bytes");
static_assert(sizeof(WebMeshInst) == 36, "WebMeshInst must be 36 bytes");
static_assert(sizeof(WebLineSeg) == 28, "WebLineSeg must be 28 bytes");
static_assert(sizeof(WebPointVert) == 16, "WebPointVert must be 16 bytes");

struct WebMeshAsset
{
	uint32_t meshId = 0;
	uint32_t vCount = 0;
	uint32_t iCount = 0;
	std::vector<float> vertices;
	std::vector<float> normals;
	std::vector<uint32_t> indices;
};

struct WebCameraView
{
	float zoom = 35.0f;
	float azimuth = 45.0f;
	float elevation = 25.0f;
	float dx = 0.0f;
	float dy = 0.0f;
	bool valid = false;
};

struct WebFrameCapture
{
	std::vector<WebPrimInst> prims;
	std::vector<WebMeshInst> meshInsts;
	std::vector<WebLineSeg> lines;
	std::vector<WebPointVert> points;

	void clear()
	{
		prims.clear();
		meshInsts.clear();
		lines.clear();
		points.clear();
	}
};

// Capture control API (used by web_worker.cpp)
void fwWebResetDemoCaches();
void fwWebResetCamera();
WebCameraView fwWebGetCamera();
void fwWebBeginCapture();
const WebFrameCapture& fwWebGetCapture();
std::vector<WebMeshAsset> fwWebTakePendingMeshes();
