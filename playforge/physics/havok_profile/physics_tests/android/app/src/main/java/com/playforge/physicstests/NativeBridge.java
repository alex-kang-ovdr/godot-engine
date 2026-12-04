package com.playforge.physicstests;

public final class NativeBridge {
    static {
        System.loadLibrary("c++_shared");
        System.loadLibrary("physicstests_android");
    }

    public static native void nativeInit(String nativeLibDir);
    public static native void nativeSurfaceCreated();
    public static native void nativeSurfaceChanged(int width, int height);
    public static native void nativeRenderFrame();
    public static native String nativeGetDemoCatalogJson();
    public static native void nativeSetDemo(int demoIdx);
    public static native void nativeToggleEngine(int engineIdx);
    public static native void nativeSetThreads(int threads);
    public static native void nativeSetSleep(boolean allowSleep);
    public static native void nativeSetSolverIterations(int joltVel, int joltPos, int havokIters);
    public static native void nativeSetPlaying(boolean playing);
    public static native void nativeReset();
    public static native void nativeStepOnce();
    public static native void nativeResetCamera();
    public static native void nativeCameraLook(float dx, float dy);
    public static native void nativeCameraFly(float fwd, float right, float up, float dt);
    public static native void nativeCameraZoom(float delta);
    public static native int nativeTriggerBlast(float screenX, float screenY, float charge);
    public static native String nativeGetHudStateJson();
}
