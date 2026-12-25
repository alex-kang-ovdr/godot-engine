#include <gdextension_interface.h>
#include <cstring>
struct Vec { float x,y,z; };
extern "C" int simulate_ball(Vec *,Vec,Vec,Vec);

namespace {
GDExtensionInterfaceGetProcAddress proc;
GDExtensionClassLibraryPtr library;
template<class T> T api(const char *name) { return reinterpret_cast<T>(proc(name)); }


constexpr auto VECTOR = GDEXTENSION_VARIANT_TYPE_VECTOR3;
constexpr auto PATH = GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY;
GDExtensionPtrDestructor destroy_string, destroy_name, destroy_path;
GDExtensionInterfaceStringNewWithUtf8Chars make_string;
GDExtensionVariantFromTypeConstructorFunc from_path;
GDExtensionTypeFromVariantConstructorFunc to_vector;
GDExtensionInterfaceVariantGetType variant_type;
GDExtensionInterfacePackedVector3ArrayOperatorIndex index_path;
GDExtensionPtrBuiltInMethod resize_path;
GDExtensionPtrConstructor make_path;

struct Name {
    void *storage = nullptr;
    explicit Name(const char *s) {
        api<GDExtensionInterfaceStringNameNewWithLatin1Chars>("string_name_new_with_latin1_chars")(&storage, s, false);
    }
    ~Name() { destroy_name(&storage); }
    Name(const Name &) = delete;
};


void ptrcall(void *, void *, const void *const *args, void *result) {
    Vec points[260];
    const auto vec = [&](int i) { Vec v; std::memcpy(&v,args[i],sizeof(v)); return v; };
    GDExtensionInt size = simulate_ball(points,vec(0),vec(1),vec(2));
    const void *params[] = {&size};
    GDExtensionInt error = 0;
    resize_path(result,params,&error,1);
    if (!error) std::memcpy(index_path(result,0),points,sizeof(Vec)*size);
}

void call(void *, void *, const void *const *args, GDExtensionInt count,
          void *result, GDExtensionCallError *error) {
    if (count!=3) {
        error->error = count<3 ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
        error->expected = 3;
        return;
    }
    Vec vectors[3];
    const void *values[3]{};
    for (int i=0;i<3;++i) {
        if (variant_type(args[i])!=VECTOR) {
            error->error = GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;
            error->argument = i;
            error->expected = VECTOR;
            return;
        }
        to_vector(vectors+i,const_cast<void *>(args[i]));
        values[i] = vectors+i;
    }
    void *out[2]{};
    make_path(out,nullptr);
    ptrcall(nullptr,nullptr,values,out);
    api<GDExtensionInterfaceVariantDestroy>("variant_destroy")(result);
    from_path(result,out);
    destroy_path(out);
    error->error = GDEXTENSION_CALL_OK;
}

void initialize(void *, GDExtensionInitializationLevel level) {
    if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
    const auto destructor = api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor");
    destroy_string = destructor(GDEXTENSION_VARIANT_TYPE_STRING);
    destroy_name = destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    destroy_path = destructor(PATH);
    make_string = api<GDExtensionInterfaceStringNewWithUtf8Chars>("string_new_with_utf8_chars");
    from_path = api<GDExtensionInterfaceGetVariantFromTypeConstructor>("get_variant_from_type_constructor")(PATH);
    to_vector = api<GDExtensionInterfaceGetVariantToTypeConstructor>("get_variant_to_type_constructor")(VECTOR);
    variant_type = api<GDExtensionInterfaceVariantGetType>("variant_get_type");
    index_path = api<GDExtensionInterfacePackedVector3ArrayOperatorIndex>("packed_vector3_array_operator_index");
    make_path = api<GDExtensionInterfaceVariantGetPtrConstructor>("variant_get_ptr_constructor")(PATH,0);
    Name resize("resize");
    resize_path = api<GDExtensionInterfaceVariantGetPtrBuiltinMethod>("variant_get_ptr_builtin_method")(PATH,&resize.storage,848867239);
    Name type("BallSimulator"), base("Object"), method("simulate"), empty("");
    GDExtensionClassCreationInfo6 cls{};
    cls.is_abstract = true;
    cls.is_exposed = true;
    cls.free_instance_func = [](void *, void *) {};
    api<GDExtensionInterfaceClassdbRegisterExtensionClass6>("classdb_register_extension_class6")(
        library, &type.storage, &base.storage, &cls);
    Name start("start"), velocity("velocity"), spin("rpm");
    void *hint = nullptr;
    make_string(&hint, "");
    auto info = [&](Name &name) {
        return GDExtensionPropertyInfo{VECTOR, &name.storage, &empty.storage, 0, &hint, 6};
    };
    GDExtensionPropertyInfo args[] = {info(start),info(velocity),info(spin)};
    GDExtensionClassMethodArgumentMetadata metadata[3]{};
    auto ret = info(empty);
    ret.type = PATH;
    GDExtensionClassMethodInfo binding{};
    binding.name = &method.storage;
    binding.call_func = call;
    binding.ptrcall_func = ptrcall;
    binding.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
    binding.has_return_value = true;
    binding.return_value_info = &ret;
    binding.argument_count = 3;
    binding.arguments_info = args;
    binding.arguments_metadata = metadata;
    api<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>("classdb_register_extension_class_method")(
        library, &type.storage, &binding);
    destroy_string(&hint);
}

void terminate(void *, GDExtensionInitializationLevel level) {
    if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
    Name type("BallSimulator");
    api<GDExtensionInterfaceClassdbUnregisterExtensionClass>("classdb_unregister_extension_class")(library, &type.storage);
}
}

extern "C" __declspec(dllexport) GDExtensionBool ball_simulator_init(GDExtensionInterfaceGetProcAddress get_proc,
        GDExtensionClassLibraryPtr owner, GDExtensionInitialization *init) {
    if (!get_proc("classdb_register_extension_class6")) return false;
    proc = get_proc;
    library = owner;
    init->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
    init->initialize = initialize;
    init->deinitialize = terminate;
    return true;
}
