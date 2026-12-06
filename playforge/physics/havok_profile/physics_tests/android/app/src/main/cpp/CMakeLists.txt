cmake_minimum_required(VERSION 3.22.1)
project(physicstests_android LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_C_STANDARD 11)

# Root paths relative to android/app/src/main/cpp
get_filename_component(PT_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../../../.." ABSOLUTE)
get_filename_component(GODOT_ROOT "${PT_ROOT}/../../../.." ABSOLUTE)

set(PT_SRC "${PT_ROOT}/src")
set(PT_APP_SRC "${PT_ROOT}/thirdparty/physicstests/Application/App_Testsuite/Src")
set(PT_FW_SRC "${PT_ROOT}/thirdparty/physicstests/libraries/Lib_Framework/Src")
set(PT_BULLET_SRC "${PT_ROOT}/thirdparty/physicstests/Externals/Bullet/bullet-2.76/src")
set(JOLT_FORGE_ROOT "${GODOT_ROOT}/thirdparty/jolt_physics")
set(JOLT_STOCK_ROOT "${PT_ROOT}/build_staging/jolt_stock/thirdparty/jolt_physics")
if(NOT EXISTS "${JOLT_STOCK_ROOT}/Jolt/RegisterTypes.cpp")
    set(JOLT_STOCK_ROOT "${JOLT_FORGE_ROOT}")
endif()

set(HAVOK_SDK_ROOT "D:/SDK/hk2025_1_1_r1" CACHE PATH "Havok 2025.1.1 SDK root")

# Common flags
set(COMMON_CXX_FLAGS -O3 -fno-math-errno -fno-trapping-math -ffp-contract=fast -DNDEBUG -fPIC -fvisibility=hidden -ffunction-sections -fdata-sections -Wno-deprecated-declarations -Wno-unused-parameter)
set(ARM64_FORGE_CXX_FLAGS "")
if(ANDROID_ABI STREQUAL "arm64-v8a")
    # PlayForge P0-2: Runtime ARMv8.1+ LSE single-instruction atomics with 100% ARMv8.0 fallback compatibility
    list(APPEND ARM64_FORGE_CXX_FLAGS -moutline-atomics)
endif()
set(COMMON_STRIP_LINK_FLAGS -Wl,--gc-sections -Wl,--icf=safe -Wl,--strip-all)
set(FORGE_LTO_CXX_FLAGS -flto=thin)
set(FORGE_LTO_LINK_FLAGS -flto=thin -fuse-ld=lld ${COMMON_STRIP_LINK_FLAGS})

# Shared PhysicsTests base sources
set(PB_COMMON_SRCS
    "${PT_APP_SRC}/Physics/pbWorld.cpp"
    "${PT_APP_SRC}/Physics/pbHull.cpp"
)

# ---------------------------------------------------------------------------
# Helper: collect Jolt Physics C++ sources (excluding renderer/debug-only files)
# ---------------------------------------------------------------------------
function(collect_jolt_sources JOLT_DIR OUT_VAR)
    file(GLOB_RECURSE _all "${JOLT_DIR}/Jolt/*.cpp")
    set(_filtered "")
    foreach(_f ${_all})
        if(_f MATCHES "/Renderer/" OR _f MATCHES "DebugRenderer" OR _f MATCHES "ProfileDump")
            continue()
        endif()
        list(APPEND _filtered "${_f}")
    endforeach()
    set(${OUT_VAR} "${_filtered}" PARENT_SCOPE)
endfunction()

# ---------------------------------------------------------------------------
# 1. libpb_jolt_forge.so (Isolated Jolt Forge Stage 6/7)
# ---------------------------------------------------------------------------
collect_jolt_sources("${JOLT_FORGE_ROOT}" JOLT_FORGE_SRCS)
add_library(pb_jolt_forge SHARED
    ${JOLT_FORGE_SRCS}
    "${PT_SRC}/pbJoltWorld.cpp"
    ${PB_COMMON_SRCS}
)
target_compile_definitions(pb_jolt_forge PRIVATE PB_JOLT_FORGE NDEBUG)
target_compile_options(pb_jolt_forge PRIVATE ${COMMON_CXX_FLAGS} ${ARM64_FORGE_CXX_FLAGS} ${FORGE_LTO_CXX_FLAGS} -frtti -fno-exceptions)
target_link_options(pb_jolt_forge PRIVATE ${FORGE_LTO_LINK_FLAGS})
target_include_directories(pb_jolt_forge PRIVATE
    "${JOLT_FORGE_ROOT}"
    "${PT_SRC}"
    "${PT_APP_SRC}"
    "${PT_FW_SRC}"
)
target_link_libraries(pb_jolt_forge PRIVATE log m)

# ---------------------------------------------------------------------------
# 2. libpb_jolt_stock.so (Isolated Jolt Stock Godot 4.7.2 Baseline)
# ---------------------------------------------------------------------------
collect_jolt_sources("${JOLT_STOCK_ROOT}" JOLT_STOCK_SRCS)
add_library(pb_jolt_stock SHARED
    ${JOLT_STOCK_SRCS}
    "${PT_SRC}/pbJoltWorld.cpp"
    ${PB_COMMON_SRCS}
)
target_compile_definitions(pb_jolt_stock PRIVATE NDEBUG)
target_compile_options(pb_jolt_stock PRIVATE ${COMMON_CXX_FLAGS} -frtti -fno-exceptions)
target_link_options(pb_jolt_stock PRIVATE ${COMMON_STRIP_LINK_FLAGS})
target_include_directories(pb_jolt_stock PRIVATE
    "${JOLT_STOCK_ROOT}"
    "${PT_SRC}"
    "${PT_APP_SRC}"
    "${PT_FW_SRC}"
)
target_link_libraries(pb_jolt_stock PRIVATE log m)

# ---------------------------------------------------------------------------
# 3. libpb_havok2025.so (arm64-v8a Havok 2025.1.1 r1 static libs!)
# ---------------------------------------------------------------------------
set(HAVOK_ARM64_LIB_DIR "${HAVOK_SDK_ROOT}/Lib/android_arm64_vs2022/release")
if(ANDROID_ABI STREQUAL "arm64-v8a" AND EXISTS "${HAVOK_ARM64_LIB_DIR}/libhknpPhysics.a")
    message(STATUS "Building libpb_havok2025.so for arm64-v8a using ${HAVOK_ARM64_LIB_DIR}")
    add_library(pb_havok2025 SHARED
        "${PT_SRC}/pbHavok2025World.cpp"
        ${PB_COMMON_SRCS}
    )
    target_compile_definitions(pb_havok2025 PRIVATE
        NDEBUG
        HK_SET_FP_CONTRACT_OFF
        HK_FORCE_INLINE_DEPTH_TO_ZERO
        HK_TARGET_NAME=AndroidArm64Vs2022
    )
    target_compile_options(pb_havok2025 PRIVATE
        -O2 -DNDEBUG -fPIC -fvisibility=hidden -fno-exceptions -frtti
        -Wno-deprecated-declarations -Wno-unused-parameter -Wno-inconsistent-missing-override
    )
    target_link_options(pb_havok2025 PRIVATE -Wl,--strip-all)
    target_include_directories(pb_havok2025 PRIVATE
        "${HAVOK_SDK_ROOT}/Public/HavokSDK"
        "${PT_SRC}"
        "${PT_APP_SRC}"
        "${PT_FW_SRC}"
    )
    target_link_libraries(pb_havok2025 PRIVATE
        -Wl,--start-group
        "${HAVOK_ARM64_LIB_DIR}/libhknpPhysics.a"
        "${HAVOK_ARM64_LIB_DIR}/libhkInternal.a"
        "${HAVOK_ARM64_LIB_DIR}/libhkcdCollide.a"
        "${HAVOK_ARM64_LIB_DIR}/libhkGeometryUtilities.a"
        "${HAVOK_ARM64_LIB_DIR}/libhkVisualize.a"
        "${HAVOK_ARM64_LIB_DIR}/libhkSerialize.a"
        "${HAVOK_ARM64_LIB_DIR}/libhkBase.a"
        -Wl,--end-group
        log android m dl
    )
else()
    message(STATUS "Skipping libpb_havok2025.so for ABI=${ANDROID_ABI} (Havok arm64 libs only)")
endif()

# ---------------------------------------------------------------------------
# 4. Bullet 2.76 static library
# ---------------------------------------------------------------------------
file(GLOB_RECURSE BULLET_SRCS
    "${PT_BULLET_SRC}/LinearMath/*.cpp"
    "${PT_BULLET_SRC}/BulletCollision/*.cpp"
    "${PT_BULLET_SRC}/BulletDynamics/*.cpp"
)
add_library(bullet276 STATIC ${BULLET_SRCS})
target_compile_definitions(bullet276 PRIVATE NDEBUG)
target_compile_options(bullet276 PRIVATE -O2 -DNDEBUG -fPIC -fvisibility=hidden -Wno-everything)
target_include_directories(bullet276 PUBLIC "${PT_BULLET_SRC}")

# ---------------------------------------------------------------------------
# 5. libphysicstests_android.so (Main JNI + 92 Demos + Bullet 2.76 + GLES3)
# ---------------------------------------------------------------------------
add_library(physicstests_android SHARED
    "${CMAKE_CURRENT_LIST_DIR}/android_jni_engine.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/android_gles_renderer.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/pbClockPosix.cpp"
    "${PT_SRC}/pbBullet276World.cpp"
    "${PT_APP_SRC}/Benchmarks/pbBenchmark.cpp"
    ${PB_COMMON_SRCS}
)
target_compile_definitions(physicstests_android PRIVATE NDEBUG)
target_compile_options(physicstests_android PRIVATE -O3 -DNDEBUG -fPIC -ffunction-sections -fdata-sections ${ARM64_FORGE_CXX_FLAGS} -frtti -fexceptions -Wno-deprecated-declarations -Wno-unused-parameter)
target_link_options(physicstests_android PRIVATE ${COMMON_STRIP_LINK_FLAGS})
target_include_directories(physicstests_android PRIVATE
    "${CMAKE_CURRENT_LIST_DIR}"
    "${PT_SRC}"
    "${PT_APP_SRC}"
    "${PT_FW_SRC}"
    "${PT_BULLET_SRC}"
)
target_link_libraries(physicstests_android PRIVATE
    bullet276
    GLESv3
    EGL
    android
    log
    dl
    m
)

# ---------------------------------------------------------------------------
# 6. physicstests_cli (Headless ARM64 CLI profiler for adb shell device testing)
# ---------------------------------------------------------------------------
add_executable(physicstests_cli
    "${CMAKE_CURRENT_LIST_DIR}/android_bench_cli.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/pbClockPosix.cpp"
    "${PT_SRC}/pbBullet276World.cpp"
    "${PT_APP_SRC}/Benchmarks/pbBenchmark.cpp"
    ${PB_COMMON_SRCS}
)
target_compile_definitions(physicstests_cli PRIVATE NDEBUG)
target_compile_options(physicstests_cli PRIVATE -O3 -DNDEBUG -fPIE -ffunction-sections -fdata-sections ${ARM64_FORGE_CXX_FLAGS} -frtti -fexceptions -Wno-deprecated-declarations -Wno-unused-parameter)
target_link_options(physicstests_cli PRIVATE -pie ${COMMON_STRIP_LINK_FLAGS})
target_include_directories(physicstests_cli PRIVATE
    "${CMAKE_CURRENT_LIST_DIR}"
    "${PT_SRC}"
    "${PT_APP_SRC}"
    "${PT_FW_SRC}"
    "${PT_BULLET_SRC}"
)
target_link_libraries(physicstests_cli PRIVATE
    bullet276
    log
    dl
    m
)
