#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/variant.hpp>
#include <chrono>
#include "free_sheet.hpp"

using namespace godot;
#include "ten_solver.hpp"

class EzClothFreeSheet : public RefCounted {
    GDCLASS(EzClothFreeSheet, RefCounted)
    ez::FreeSheet sheet;
    int64_t last_ns = 0;

    static ez::Vec cm(Vector3 v) { return {100*v.x, 100*v.y, 100*v.z}; }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("configure", "vertices", "indices", "inverse_mass"),
                             &EzClothFreeSheet::configure);
        ClassDB::bind_method(D_METHOD("step", "dt", "gravity"), &EzClothFreeSheet::step);
        ClassDB::bind_method(D_METHOD("positions"), &EzClothFreeSheet::positions);
        ClassDB::bind_method(D_METHOD("last_step_ns"), &EzClothFreeSheet::last_step_ns);
    }

public:
    bool configure(const PackedVector3Array &vertices, const PackedInt32Array &indices,
                   const PackedFloat32Array &inverse_mass) {
        if (vertices.is_empty() || vertices.size() > 65535 || indices.is_empty() ||
            indices.size() > vertices.size()*12 || inverse_mass.size() != vertices.size()) return false;
        std::vector<ez::Vec> points;
        points.reserve(vertices.size());
        for (int i=0; i<vertices.size(); ++i) points.push_back(cm(vertices[i]));
        std::vector<float> weights(inverse_mass.ptr(), inverse_mass.ptr()+inverse_mass.size());
        last_ns = 0;
        return sheet.configure(points, weights, indices.ptr(), int(indices.size()));
    }

    bool step(float dt, Vector3 gravity) {
        last_ns = 0;
        const ez::Vec acceleration = cm(gravity);
        if (sheet.positions().empty() || !(dt > 0) || !std::isfinite(dt) ||
            !std::isfinite(ez::dot(acceleration, acceleration))) return false;
        using Clock = std::chrono::steady_clock;
        const auto start = Clock::now();
        sheet.step(dt, acceleration);
        last_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
        return true;
    }

    int64_t last_step_ns() const { return last_ns; }

    PackedVector3Array positions() const {
        const auto &points = sheet.positions();
        PackedVector3Array out;
        out.resize(points.size());
        auto *p = out.ptrw();
        for (const auto &v : points) *p++ = Vector3(v.x, v.y, v.z)*.01f;
        return out;
    }
};

static void initialize_sheet(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
        ClassDB::register_class<EzClothFreeSheet>();
        ClassDB::register_class<EzClothTen>();
    }
}
static void terminate_sheet(ModuleInitializationLevel) {}

extern "C" GDExtensionBool GDE_EXPORT ezcloth_sheet_init(GDExtensionInterfaceGetProcAddress proc,
        GDExtensionClassLibraryPtr library, GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject obj(proc, library, init);
    obj.register_initializer(initialize_sheet);
    obj.register_terminator(terminate_sheet);
    obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return obj.init();
}
