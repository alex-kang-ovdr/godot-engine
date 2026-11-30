#pragma once

#include <cstdint>
#include <vector>

struct AndroidCamState
{
	float posX = 0.0f, posY = 20.0f, posZ = 40.0f;
	float azimuth = 45.0f;
	float elevation = 25.0f;
	float refZoom = 30.0f;
	float flySpeed = 24.0f;

	// Default framing saved on demo load for camera reset
	float defZoom = 30.0f, defAz = 45.0f, defEl = 25.0f, defDx = 0.0f, defDy = 0.0f;
};

struct AndroidBlastFx
{
	float x = 0.0f, y = 0.0f, z = 0.0f;
	float radius = 15.0f;
	float charge = 0.5f;
	double startSec = 0.0;
	double durSec = 0.55;
};

void androidGlesOnSurfaceCreated();
void androidGlesOnSurfaceChanged(int width, int height);
void androidGlesBeginFrame();
void androidGlesEndFrame(const std::vector<AndroidBlastFx>& blasts, double nowSec);

AndroidCamState& androidGlesGetCam();
void androidGlesSetLocation(float zoom, float azimuth, float elevation, float dx, float dy, bool saveAsDefault);
void androidGlesResetCameraToDefault();
void androidGlesCameraLook(float dxPx, float dyPx);
void androidGlesCameraFly(float fwd, float right, float up, float dtSec);
void androidGlesCameraZoom(float delta);
void androidGlesSetShowGrid(bool show);
bool androidGlesUnprojectRay(float screenX, float screenY, float outOrigin[3], float outDir[3]);
void androidGlesClearMeshCache();
