// Mock il2cpp runtime used to exercise Dumping/DumpSDK.mm end-to-end on macOS.
#include "Dumping/SdkApi.h"
#include "Dumping/Il2CppConstants.h"

#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <memory>
#include <string>
#include <vector>

namespace {

struct MockClass;

struct MockString
{
    void* klass = nullptr;
    void* monitor = nullptr;
    int32_t length = 0;
    uint16_t chars[1];
};

struct MockType
{
    std::string name;
    bool byref = false;
    uint32_t attrs = 0;
    MockClass* klass = nullptr;
};

struct MockField
{
    std::string name;
    MockType* type = nullptr;
    int flags = 0;
    size_t offset = 0;
    uint64_t value = 0;
};

struct MockMethod
{
    void* ptr = nullptr;
    std::string name;
    MockType* ret = nullptr;
    std::vector<MockType*> params;
    std::vector<std::string> paramNames;
    uint32_t flags = 0;
    uint32_t implFlags = 0;
};

struct MockProperty
{
    std::string name;
    MockClass* owner = nullptr;
    int getIdx = -1;
    int setIdx = -1;
};

struct MockEvent
{
    std::string name;
    MockClass* owner = nullptr;
    int addIdx = -1;
    int removeIdx = -1;
    int raiseIdx = -1;
};

struct MockClass
{
    std::string name;
    std::string ns;
    uint32_t flags = 0x00100001u; // Public | AutoLayout
    MockClass* parent = nullptr;
    MockClass* declaring = nullptr;
    std::vector<MockClass*> interfaces;
    std::vector<MockField> fields;
    std::vector<MockMethod> methods;
    std::vector<MockProperty> props;
    std::vector<MockEvent> events;
    bool isEnum = false;
    bool isValueType = false;
    bool isInterface = false;
    int32_t instanceSize = 0;
    int32_t valueSize = 0;
    MockType* byval = nullptr;
    MockType* enumBase = nullptr;
    std::string imageName;
};

struct MockImage
{
    std::string name;
    std::vector<MockClass*> classes;
};

struct MockAssembly
{
    MockImage* image = nullptr;
};

std::vector<std::unique_ptr<MockClass>> g_classStore;
std::vector<std::unique_ptr<MockType>> g_typeStore;
std::vector<std::unique_ptr<MockImage>> g_imageStore;
std::vector<std::unique_ptr<MockAssembly>> g_assemblyStore;
std::vector<MockString*> g_stringStore;
std::vector<void*> g_assemblies;
int g_domain = 0;

// TypeInfo slots: zero-initialised globals end up in __bss of __DATA; the
// dumper's scanner must find them by matching the class pointer list.
MockClass* g_tiPlayer = nullptr;
MockClass* g_tiHud = nullptr;
MockClass* g_tiPlayerState = nullptr;
MockClass* g_tiVector3 = nullptr;
MockClass* g_tiUnrelated = nullptr;

MockImage* NewImage(const std::string& name)
{
    auto img = std::make_unique<MockImage>();
    img->name = name;
    MockImage* raw = img.get();
    g_imageStore.push_back(std::move(img));

    auto asmObj = std::make_unique<MockAssembly>();
    asmObj->image = raw;
    g_assemblies.push_back(asmObj.get());
    g_assemblyStore.push_back(std::move(asmObj));
    return raw;
}

MockClass* NewClass(MockImage* image, const std::string& ns, const std::string& name, bool bAddToImage = true)
{
    auto c = std::make_unique<MockClass>();
    c->ns = ns;
    c->name = name;
    c->imageName = image ? image->name : "";
    MockClass* raw = c.get();
    g_classStore.push_back(std::move(c));
    if (image && bAddToImage)
        image->classes.push_back(raw);
    return raw;
}

MockType* NewType(const std::string& name, MockClass* klass = nullptr, bool byref = false, uint32_t attrs = 0)
{
    auto t = std::make_unique<MockType>();
    t->name = name;
    t->klass = klass;
    t->byref = byref;
    t->attrs = attrs;
    MockType* raw = t.get();
    g_typeStore.push_back(std::move(t));
    return raw;
}

MockString* NewString(const std::string& ascii)
{
    const size_t len = ascii.size();
    auto* s = static_cast<MockString*>(calloc(1, sizeof(MockString) + sizeof(uint16_t) * len));
    s->length = static_cast<int32_t>(len);
    for (size_t i = 0; i < len; ++i)
        s->chars[i] = static_cast<uint16_t>(static_cast<unsigned char>(ascii[i]));
    s->chars[len] = 0;
    g_stringStore.push_back(s);
    return s;
}

extern "C" void MockFn_A() {}
extern "C" void MockFn_B() {}
extern "C" void MockFn_C() {}
extern "C" void MockFn_D() {}
extern "C" void MockFn_E() {}
extern "C" void MockFn_F() {}
extern "C" void MockFn_G() {}
extern "C" void MockFn_H() {}

// ---- API implementations -------------------------------------------------

void* mock_domain_get() { return &g_domain; }

void** mock_domain_get_assemblies(void*, size_t* size)
{
    if (size) *size = g_assemblies.size();
    return g_assemblies.data();
}

void* mock_assembly_get_image(void* assembly) { return static_cast<MockAssembly*>(assembly)->image; }
const char* mock_image_get_name(void* image) { return static_cast<MockImage*>(image)->name.c_str(); }
size_t mock_image_get_class_count(void* image) { return static_cast<MockImage*>(image)->classes.size(); }
void* mock_image_get_class(void* image, size_t index)
{
    auto* img = static_cast<MockImage*>(image);
    return index < img->classes.size() ? img->classes[index] : nullptr;
}

const char* mock_class_get_name(void* klass) { return static_cast<MockClass*>(klass)->name.c_str(); }
const char* mock_class_get_namespace(void* klass) { return static_cast<MockClass*>(klass)->ns.c_str(); }
int mock_class_get_flags(void* klass) { return static_cast<int>(static_cast<MockClass*>(klass)->flags); }
void* mock_class_get_parent(void* klass) { return static_cast<MockClass*>(klass)->parent; }
void* mock_class_get_declaring_type(void* klass) { return static_cast<MockClass*>(klass)->declaring; }

void* mock_class_get_interfaces(void* klass, void** iter)
{
    auto* c = static_cast<MockClass*>(klass);
    const size_t idx = reinterpret_cast<size_t>(*iter);
    if (idx >= c->interfaces.size()) return nullptr;
    *iter = reinterpret_cast<void*>(idx + 1);
    return c->interfaces[idx];
}

void* mock_class_get_fields(void* klass, void** iter)
{
    auto* c = static_cast<MockClass*>(klass);
    const size_t idx = reinterpret_cast<size_t>(*iter);
    if (idx >= c->fields.size()) return nullptr;
    *iter = reinterpret_cast<void*>(idx + 1);
    return &c->fields[idx];
}

void* mock_class_get_methods(void* klass, void** iter)
{
    auto* c = static_cast<MockClass*>(klass);
    const size_t idx = reinterpret_cast<size_t>(*iter);
    if (idx >= c->methods.size()) return nullptr;
    *iter = reinterpret_cast<void*>(idx + 1);
    return &c->methods[idx];
}

void* mock_class_get_properties(void* klass, void** iter)
{
    auto* c = static_cast<MockClass*>(klass);
    const size_t idx = reinterpret_cast<size_t>(*iter);
    if (idx >= c->props.size()) return nullptr;
    *iter = reinterpret_cast<void*>(idx + 1);
    return &c->props[idx];
}

void* mock_class_get_events(void* klass, void** iter)
{
    auto* c = static_cast<MockClass*>(klass);
    const size_t idx = reinterpret_cast<size_t>(*iter);
    if (idx >= c->events.size()) return nullptr;
    *iter = reinterpret_cast<void*>(idx + 1);
    return &c->events[idx];
}

void* mock_class_get_nested_types(void*, void**) { return nullptr; }
bool mock_class_is_enum(void* klass) { return static_cast<MockClass*>(klass)->isEnum; }
bool mock_class_is_valuetype(void* klass) { return static_cast<MockClass*>(klass)->isValueType; }
bool mock_class_is_interface(void* klass) { return static_cast<MockClass*>(klass)->isInterface; }
void* mock_class_from_type(const void* type) { return static_cast<const MockType*>(type)->klass; }
void* mock_class_get_type(void* klass) { return static_cast<MockClass*>(klass)->byval; }
void* mock_class_get_image(void* klass) { return nullptr; }
int32_t mock_class_instance_size(void* klass) { return static_cast<MockClass*>(klass)->instanceSize; }
int32_t mock_class_value_size(void* klass, uint32_t* align)
{
    if (align) *align = 8;
    return static_cast<MockClass*>(klass)->valueSize;
}
const void* mock_class_enum_basetype(void* klass) { return static_cast<MockClass*>(klass)->enumBase; }

const char* mock_field_get_name(void* field) { return static_cast<MockField*>(field)->name.c_str(); }
const void* mock_field_get_type(void* field) { return static_cast<MockField*>(field)->type; }
int mock_field_get_flags(void* field) { return static_cast<MockField*>(field)->flags; }
size_t mock_field_get_offset(void* field) { return static_cast<MockField*>(field)->offset; }
void mock_field_static_get_value(void* field, void* value)
{
    auto* f = static_cast<MockField*>(field);
    memcpy(value, &f->value, sizeof(uint64_t));
}

const char* mock_method_get_name(const void* method) { return static_cast<const MockMethod*>(method)->name.c_str(); }
uint32_t mock_method_get_flags(const void* method, uint32_t* impl)
{
    auto* m = static_cast<const MockMethod*>(method);
    if (impl) *impl = m->implFlags;
    return m->flags;
}
uint32_t mock_method_get_param_count(const void* method)
{
    return static_cast<uint32_t>(static_cast<const MockMethod*>(method)->params.size());
}
const void* mock_method_get_param(const void* method, uint32_t index)
{
    auto* m = static_cast<const MockMethod*>(method);
    return index < m->params.size() ? m->params[index] : nullptr;
}
const char* mock_method_get_param_name(const void* method, uint32_t index)
{
    auto* m = static_cast<const MockMethod*>(method);
    return index < m->paramNames.size() ? m->paramNames[index].c_str() : "";
}
const void* mock_method_get_return_type(const void* method) { return static_cast<const MockMethod*>(method)->ret; }
uint32_t mock_method_get_token(const void*) { return 0; }

const char* mock_property_get_name(void* prop) { return static_cast<MockProperty*>(prop)->name.c_str(); }
void* mock_property_get_get_method(void* prop)
{
    auto* p = static_cast<MockProperty*>(prop);
    return (p->getIdx >= 0 && p->owner) ? &p->owner->methods[static_cast<size_t>(p->getIdx)] : nullptr;
}
void* mock_property_get_set_method(void* prop)
{
    auto* p = static_cast<MockProperty*>(prop);
    return (p->setIdx >= 0 && p->owner) ? &p->owner->methods[static_cast<size_t>(p->setIdx)] : nullptr;
}

const char* mock_event_get_name(void* ev) { return static_cast<MockEvent*>(ev)->name.c_str(); }
void* mock_event_get_add_method(void* ev)
{
    auto* e = static_cast<MockEvent*>(ev);
    return (e->addIdx >= 0 && e->owner) ? &e->owner->methods[static_cast<size_t>(e->addIdx)] : nullptr;
}
void* mock_event_get_remove_method(void* ev)
{
    auto* e = static_cast<MockEvent*>(ev);
    return (e->removeIdx >= 0 && e->owner) ? &e->owner->methods[static_cast<size_t>(e->removeIdx)] : nullptr;
}
void* mock_event_get_raise_method(void* ev)
{
    auto* e = static_cast<MockEvent*>(ev);
    return (e->raiseIdx >= 0 && e->owner) ? &e->owner->methods[static_cast<size_t>(e->raiseIdx)] : nullptr;
}

char* mock_type_get_name(const void* type) { return strdup(static_cast<const MockType*>(type)->name.c_str()); }
bool mock_type_is_byref(const void* type) { return static_cast<const MockType*>(type)->byref; }
uint32_t mock_type_get_attrs(const void* type) { return static_cast<const MockType*>(type)->attrs; }

int32_t mock_string_length(void* str) { return static_cast<MockString*>(str)->length; }
uint16_t* mock_string_chars(void* str) { return static_cast<MockString*>(str)->chars; }
void mock_free(void* ptr) { free(ptr); }
void* mock_thread_attach(void*) { return nullptr; }
void mock_thread_detach(void*) {}
bool mock_is_vm_thread(void*) { return true; }

// Bind the mock functions to the export table.
void BindMockApi()
{
    SdkApi.DomainGet = mock_domain_get;
    SdkApi.DomainGetAssemblies = mock_domain_get_assemblies;
    SdkApi.AssemblyGetImage = mock_assembly_get_image;
    SdkApi.ImageGetName = mock_image_get_name;
    SdkApi.ImageGetClassCount = mock_image_get_class_count;
    SdkApi.ImageGetClass = mock_image_get_class;
    SdkApi.ClassForEach = nullptr;

    SdkApi.ClassGetName = mock_class_get_name;
    SdkApi.ClassGetNamespace = mock_class_get_namespace;
    SdkApi.ClassGetFlags = mock_class_get_flags;
    SdkApi.ClassGetParent = mock_class_get_parent;
    SdkApi.ClassGetDeclaringType = mock_class_get_declaring_type;
    SdkApi.ClassGetInterfaces = mock_class_get_interfaces;
    SdkApi.ClassGetFields = mock_class_get_fields;
    SdkApi.ClassGetMethods = mock_class_get_methods;
    SdkApi.ClassGetProperties = mock_class_get_properties;
    SdkApi.ClassGetEvents = mock_class_get_events;
    SdkApi.ClassGetNestedTypes = mock_class_get_nested_types;
    SdkApi.ClassIsEnum = mock_class_is_enum;
    SdkApi.ClassIsValueType = mock_class_is_valuetype;
    SdkApi.ClassIsInterface = mock_class_is_interface;
    SdkApi.ClassEnumBaseType = mock_class_enum_basetype;
    SdkApi.ClassFromType = mock_class_from_type;
    SdkApi.ClassGetType = mock_class_get_type;
    SdkApi.ClassGetImage = mock_class_get_image;
    SdkApi.ClassInstanceSize = mock_class_instance_size;
    SdkApi.ClassValueSize = mock_class_value_size;

    SdkApi.FieldGetName = mock_field_get_name;
    SdkApi.FieldGetType = mock_field_get_type;
    SdkApi.FieldGetFlags = mock_field_get_flags;
    SdkApi.FieldGetOffset = mock_field_get_offset;
    SdkApi.FieldStaticGetValue = mock_field_static_get_value;

    SdkApi.MethodGetName = mock_method_get_name;
    SdkApi.MethodGetFlags = mock_method_get_flags;
    SdkApi.MethodGetParamCount = mock_method_get_param_count;
    SdkApi.MethodGetParam = mock_method_get_param;
    SdkApi.MethodGetParamName = mock_method_get_param_name;
    SdkApi.MethodGetReturnType = mock_method_get_return_type;
    SdkApi.MethodGetToken = mock_method_get_token;

    SdkApi.PropertyGetName = mock_property_get_name;
    SdkApi.PropertyGetGetMethod = mock_property_get_get_method;
    SdkApi.PropertyGetSetMethod = mock_property_get_set_method;

    SdkApi.EventGetName = mock_event_get_name;
    SdkApi.EventGetAddMethod = mock_event_get_add_method;
    SdkApi.EventGetRemoveMethod = mock_event_get_remove_method;
    SdkApi.EventGetRaiseMethod = mock_event_get_raise_method;

    SdkApi.TypeGetName = mock_type_get_name;
    SdkApi.TypeIsByref = mock_type_is_byref;
    SdkApi.TypeGetAttrs = mock_type_get_attrs;

    SdkApi.StringLength = mock_string_length;
    SdkApi.StringChars = mock_string_chars;
    SdkApi.Free = mock_free;
    SdkApi.ThreadAttach = mock_thread_attach;
    SdkApi.ThreadDetach = mock_thread_detach;
    SdkApi.IsVmThread = mock_is_vm_thread;
}

} // namespace

extern "C" void MockIl2Cpp_Init()
{
    MockImage* imgCore = NewImage("Assembly-CSharp.dll");
    MockImage* imgUnity = NewImage("UnityEngine.CoreModule.dll");
    MockImage* imgMscorlib = NewImage("mscorlib.dll");
    MockImage* imgLogic = NewImage("GameLogic.dll");

    // --- mscorlib ---------------------------------------------------------
    MockClass* cObject = NewClass(imgMscorlib, "System", "Object");
    MockClass* cString = NewClass(imgMscorlib, "System", "String");
    MockClass* cAction = NewClass(imgMscorlib, "System", "Action");
    MockClass* cInt32 = NewClass(imgMscorlib, "System", "Int32");
    MockClass* cSingle = NewClass(imgMscorlib, "System", "Single");
    MockClass* cBoolean = NewClass(imgMscorlib, "System", "Boolean");
    MockClass* cInt64 = NewClass(imgMscorlib, "System", "Int64");
    MockClass* cUInt32 = NewClass(imgMscorlib, "System", "UInt32");
    MockClass* cByte = NewClass(imgMscorlib, "System", "Byte");
    MockClass* cSByte = NewClass(imgMscorlib, "System", "SByte");
    MockClass* cInt16 = NewClass(imgMscorlib, "System", "Int16");
    MockClass* cUInt16 = NewClass(imgMscorlib, "System", "UInt16");
    MockClass* cUInt64 = NewClass(imgMscorlib, "System", "UInt64");
    MockClass* cDouble = NewClass(imgMscorlib, "System", "Double");
    MockClass* cChar = NewClass(imgMscorlib, "System", "Char");
    MockClass* cList1 = NewClass(imgMscorlib, "System.Collections.Generic", "List`1");
    for (MockClass* c : { cInt32, cSingle, cBoolean, cInt64, cUInt32, cByte, cSByte, cInt16, cUInt16, cUInt64, cDouble, cChar })
    {
        c->isValueType = true;
        c->valueSize = (c == cInt64 || c == cUInt64 || c == cDouble) ? 8 : (c == cInt16 || c == cUInt16 || c == cChar || c == cSingle) ? 4 : 4;
        c->instanceSize = c->valueSize;
    }
    cString->parent = cObject;
    cAction->parent = cObject;
    cObject->instanceSize = 0x10;
    cString->instanceSize = 0x14;
    cAction->instanceSize = 0x18;
    cList1->parent = cObject;
    cList1->instanceSize = 0x20;

    MockType* tObject = NewType("System.Object", cObject);
    MockType* tString = NewType("System.String", cString);
    MockType* tAction = NewType("System.Action", cAction);
    MockType* tInt32 = NewType("System.Int32", cInt32);
    MockType* tSingle = NewType("System.Single", cSingle);
    MockType* tBoolean = NewType("System.Boolean", cBoolean);
    MockType* tInt64 = NewType("System.Int64", cInt64);
    MockType* tUInt32 = NewType("System.UInt32", cUInt32);
    MockType* tByte = NewType("System.Byte", cByte);
    MockType* tSByte = NewType("System.SByte", cSByte);
    MockType* tInt16 = NewType("System.Int16", cInt16);
    MockType* tUInt16 = NewType("System.UInt16", cUInt16);
    MockType* tUInt64 = NewType("System.UInt64", cUInt64);
    MockType* tDouble = NewType("System.Double", cDouble);
    MockType* tChar = NewType("System.Char", cChar);
    // Fake classes for synthetic types so the class-based type-name resolver
    // (class_from_type + class_get_name) can render them without type_get_name.
    MockClass* cVoid = NewClass(nullptr, "System", "Void", false);
    MockClass* cT = NewClass(nullptr, "", "T", false);
    MockClass* cStringArray = NewClass(nullptr, "", "string[]", false);
    MockType* tVoid = NewType("System.Void", cVoid);
    MockType* tList1Def = NewType("System.Collections.Generic.List`1", cList1);
    MockType* tListInt = NewType("System.Collections.Generic.List<System.Int32>", cList1);
    MockType* tStringArray = NewType("System.String[]", cStringArray);

    cObject->byval = tObject;
    cString->byval = tString;
    cAction->byval = tAction;
    cInt32->byval = tInt32;
    cSingle->byval = tSingle;
    cBoolean->byval = tBoolean;
    cInt64->byval = tInt64;
    cUInt32->byval = tUInt32;
    cByte->byval = tByte;
    cSByte->byval = tSByte;
    cInt16->byval = tInt16;
    cUInt16->byval = tUInt16;
    cUInt64->byval = tUInt64;
    cDouble->byval = tDouble;
    cChar->byval = tChar;
    cList1->byval = tList1Def;

    // --- UnityEngine ------------------------------------------------------
    MockClass* cMono = NewClass(imgUnity, "UnityEngine", "MonoBehaviour");
    cMono->parent = cObject;
    cMono->instanceSize = 0x18;
    cMono->byval = NewType("UnityEngine.MonoBehaviour", cMono);

    MockClass* cVector3 = NewClass(imgUnity, "UnityEngine", "Vector3");
    cVector3->parent = cObject;
    cVector3->isValueType = true;
    cVector3->valueSize = 12;
    cVector3->instanceSize = 16;
    cVector3->byval = NewType("UnityEngine.Vector3", cVector3);
    cVector3->fields.push_back({ "x", tSingle, FIELD_ATTRIBUTE_PUBLIC, 0, 0 });
    cVector3->fields.push_back({ "y", tSingle, FIELD_ATTRIBUTE_PUBLIC, 4, 0 });
    cVector3->fields.push_back({ "z", tSingle, FIELD_ATTRIBUTE_PUBLIC, 8, 0 });
    MockType* tVector3 = cVector3->byval;

    // --- Assembly-CSharp: interfaces, enum, struct -----------------------
    MockClass* cIDamageable = NewClass(imgCore, "MyGame", "IDamageable");
    cIDamageable->isInterface = true;
    cIDamageable->flags = TYPE_ATTRIBUTE_PUBLIC | TYPE_ATTRIBUTE_INTERFACE | TYPE_ATTRIBUTE_ABSTRACT;
    cIDamageable->byval = NewType("MyGame.IDamageable", cIDamageable);

    MockClass* cPlayerState = NewClass(imgCore, "MyGame", "PlayerState");
    cPlayerState->isEnum = true;
    cPlayerState->valueSize = 4;
    cPlayerState->instanceSize = 4;
    cPlayerState->enumBase = tInt32;
    cPlayerState->byval = NewType("MyGame.PlayerState", cPlayerState);
    cPlayerState->fields.push_back({ "value__", tInt32, FIELD_ATTRIBUTE_PUBLIC, 0, 0 });
    cPlayerState->fields.push_back({ "Idle", tInt32, FIELD_ATTRIBUTE_PUBLIC | FIELD_ATTRIBUTE_STATIC | FIELD_ATTRIBUTE_LITERAL, 0, 0 });
    cPlayerState->fields.push_back({ "Run", tInt32, FIELD_ATTRIBUTE_PUBLIC | FIELD_ATTRIBUTE_STATIC | FIELD_ATTRIBUTE_LITERAL, 0, 1 });
    cPlayerState->fields.push_back({ "Dead", tInt32, FIELD_ATTRIBUTE_PUBLIC | FIELD_ATTRIBUTE_STATIC | FIELD_ATTRIBUTE_LITERAL, 0, 2 });

    MockClass* cPoint = NewClass(imgCore, "MyGame", "Point");
    cPoint->isValueType = true;
    cPoint->valueSize = 12;
    cPoint->instanceSize = 16;
    cPoint->byval = NewType("MyGame.Point", cPoint);
    cPoint->fields.push_back({ "X", tSingle, FIELD_ATTRIBUTE_PUBLIC, 0, 0 });
    cPoint->fields.push_back({ "Y", tSingle, FIELD_ATTRIBUTE_PUBLIC, 4, 0 });
    cPoint->fields.push_back({ "Tag", tInt32, FIELD_ATTRIBUTE_PUBLIC, 8, 0 });
    MockType* tPoint = cPoint->byval;

    // --- Player ------------------------------------------------------------
    MockClass* cPlayer = NewClass(imgCore, "MyGame", "Player");
    cPlayer->parent = cMono;
    cPlayer->interfaces.push_back(cIDamageable);
    cPlayer->instanceSize = 0x48;
    cPlayer->byval = NewType("MyGame.Player", cPlayer);
    MockType* tPlayer = cPlayer->byval;

    cPlayer->fields.push_back({ "hp", tInt32, FIELD_ATTRIBUTE_PUBLIC, 0x10, 0 });
    cPlayer->fields.push_back({ "maxHp", tInt32, FIELD_ATTRIBUTE_PRIVATE, 0x14, 0 });
    cPlayer->fields.push_back({ "name", tString, FIELD_ATTRIBUTE_PUBLIC, 0x18, 0 });
    cPlayer->fields.push_back({ "position", tVector3, FIELD_ATTRIBUTE_PUBLIC, 0x20, 0 });
    cPlayer->fields.push_back({ "velocity", tVector3, FIELD_ATTRIBUTE_PUBLIC, 0x2C, 0 });
    cPlayer->fields.push_back({ "target", tPlayer, FIELD_ATTRIBUTE_PUBLIC, 0x38, 0 });
    cPlayer->fields.push_back({ "enemyList", tListInt, FIELD_ATTRIBUTE_PUBLIC, 0x40, 0 });

    cPlayer->fields.push_back({ "InstanceCount", tInt32, FIELD_ATTRIBUTE_PUBLIC | FIELD_ATTRIBUTE_STATIC, 0x0, 0 });
    cPlayer->fields.push_back({ "DefaultName", tString, FIELD_ATTRIBUTE_PUBLIC | FIELD_ATTRIBUTE_STATIC, 0x8, 0 });
    cPlayer->fields.push_back({ "MaxLevel", tInt32, FIELD_ATTRIBUTE_PUBLIC | FIELD_ATTRIBUTE_STATIC | FIELD_ATTRIBUTE_LITERAL, 0x0, 100 });
    cPlayer->fields.push_back({ "Title", tString, FIELD_ATTRIBUTE_PUBLIC | FIELD_ATTRIBUTE_STATIC | FIELD_ATTRIBUTE_LITERAL, 0x0,
                                reinterpret_cast<uint64_t>(NewString("Hero")) });

    MockType* tSingleOut = NewType("System.Single&", cSingle, true, PARAM_ATTRIBUTE_OUT);
    MockType* tSingleIn = NewType("System.Single&", cSingle, true, PARAM_ATTRIBUTE_IN);
    MockType* tPlayerOut = NewType("MyGame.Player&", cPlayer, true, PARAM_ATTRIBUTE_OUT);

    // method indices
    const int miTakeDamage = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ (void*)&MockFn_A, "TakeDamage", tVoid, { tInt32, tSingleOut }, { "damage", "scale" }, METHOD_ATTRIBUTE_PUBLIC, 0 });
    const int miHeal = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ (void*)&MockFn_B, "Heal", tBoolean, { tInt32 }, { "amount" }, METHOD_ATTRIBUTE_PUBLIC, 0 });
    const int miGetHp = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ (void*)&MockFn_C, "get_Hp", tInt32, {}, {}, METHOD_ATTRIBUTE_PUBLIC | METHOD_ATTRIBUTE_SPECIAL_NAME, 0 });
    const int miSetHp = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ (void*)&MockFn_D, "set_Hp", tVoid, { tInt32 }, { "value" }, METHOD_ATTRIBUTE_PUBLIC | METHOD_ATTRIBUTE_SPECIAL_NAME, 0 });
    const int miGetIsDead = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ (void*)&MockFn_E, "get_IsDead", tBoolean, {}, {}, METHOD_ATTRIBUTE_PUBLIC | METHOD_ATTRIBUTE_SPECIAL_NAME, 0 });
    const int miFindPlayer = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ (void*)&MockFn_F, "FindPlayer", tPlayer, { tString, tPlayerOut }, { "name", "result" }, METHOD_ATTRIBUTE_PUBLIC | METHOD_ATTRIBUTE_STATIC, 0 });
    const int miTryGetScale = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ (void*)&MockFn_G, "TryGetScale", tBoolean, { tSingleIn, tSingleOut }, { "scale", "result" }, METHOD_ATTRIBUTE_PUBLIC, 0 });
    const int miGetPosition = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ (void*)&MockFn_H, "GetPosition", tVector3, {}, {}, METHOD_ATTRIBUTE_PUBLIC, 0 });
    const int miAddOnDeath = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ (void*)&MockFn_A, "add_OnDeath", tVoid, { tAction }, { "handler" }, METHOD_ATTRIBUTE_PUBLIC | METHOD_ATTRIBUTE_SPECIAL_NAME, 0 });
    const int miRmOnDeath = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ (void*)&MockFn_B, "remove_OnDeath", tVoid, { tAction }, { "handler" }, METHOD_ATTRIBUTE_PUBLIC | METHOD_ATTRIBUTE_SPECIAL_NAME, 0 });
    const int miAbstract = static_cast<int>(cPlayer->methods.size());
    cPlayer->methods.push_back({ nullptr, "AbstractNoCode", tVoid, {}, {}, METHOD_ATTRIBUTE_PUBLIC | METHOD_ATTRIBUTE_ABSTRACT, 0 });

    cPlayer->props.push_back({ "Hp", cPlayer, miGetHp, miSetHp });
    cPlayer->props.push_back({ "IsDead", cPlayer, miGetIsDead, -1 });
    cPlayer->events.push_back({ "OnDeath", cPlayer, miAddOnDeath, miRmOnDeath, -1 });
    (void)miTakeDamage; (void)miHeal; (void)miFindPlayer; (void)miTryGetScale; (void)miGetPosition; (void)miAbstract;

    // --- Outer / Inner / Box`1 --------------------------------------------
    MockClass* cOuter = NewClass(imgCore, "MyGame", "Outer");
    cOuter->parent = cObject;
    cOuter->instanceSize = 0x18;
    cOuter->byval = NewType("MyGame.Outer", cOuter);

    MockClass* cInner = NewClass(imgCore, "MyGame", "Inner");
    cInner->parent = cObject;
    cInner->declaring = cOuter;
    cInner->flags = TYPE_ATTRIBUTE_NESTED_PUBLIC | TYPE_ATTRIBUTE_SEALED;
    cInner->instanceSize = 0x20;
    cInner->byval = NewType("MyGame.Outer.Inner", cInner);
    cInner->fields.push_back({ "owner", cOuter->byval, FIELD_ATTRIBUTE_PUBLIC, 0x10, 0 });
    cInner->fields.push_back({ "bonus", tInt32, FIELD_ATTRIBUTE_PUBLIC, 0x18, 0 });
    cInner->methods.push_back({ (void*)&MockFn_C, "Ping", tInt32, {}, {}, METHOD_ATTRIBUTE_PUBLIC, 0 });
    cOuter->fields.push_back({ "inner", cInner->byval, FIELD_ATTRIBUTE_PUBLIC, 0x10, 0 });

    MockClass* cBox = NewClass(imgCore, "MyGame", "Box`1");
    cBox->parent = cObject;
    cBox->instanceSize = 0x18;
    cBox->byval = NewType("MyGame.Box`1", cBox);
    MockType* tGenericT = NewType("T", cT);
    cBox->fields.push_back({ "Value", tGenericT, FIELD_ATTRIBUTE_PUBLIC, 0x10, 0 });
    cBox->methods.push_back({ (void*)&MockFn_D, "Get", tGenericT, {}, {}, METHOD_ATTRIBUTE_PUBLIC, 0 });

    // --- GameLogic.Hud -----------------------------------------------------
    MockClass* cHud = NewClass(imgLogic, "MyGame", "Hud");
    cHud->parent = cMono;
    cHud->instanceSize = 0x28;
    cHud->byval = NewType("MyGame.Hud", cHud);
    cHud->fields.push_back({ "player", tPlayer, FIELD_ATTRIBUTE_PUBLIC, 0x10, 0 });
    cHud->fields.push_back({ "enabled", tBoolean, FIELD_ATTRIBUTE_PUBLIC, 0x18, 0 });
    cHud->fields.push_back({ "names", tStringArray, FIELD_ATTRIBUTE_PUBLIC, 0x20, 0 });
    cHud->methods.push_back({ (void*)&MockFn_H, "Show", tVoid, { tString }, { "text" }, METHOD_ATTRIBUTE_PUBLIC, 0 });
    cHud->props.push_back({ "Player", cHud, -1, -1 }); // no getter/setter: must be skipped

    // TypeInfo slots for the scanner.
    g_tiPlayer = cPlayer;
    g_tiHud = cHud;
    g_tiPlayerState = cPlayerState;
    g_tiVector3 = cVector3;
    g_tiUnrelated = nullptr;

    (void)tInt64; (void)tUInt32; (void)tByte; (void)tSByte; (void)tInt16; (void)tUInt16; (void)tUInt64; (void)tDouble; (void)tChar;
    (void)cAction; (void)cPoint; (void)tPoint;

    BindMockApi();
}

namespace {
uintptr_t QueryTypeInfoSlot(const char* name)
{
    if (!name) return 0;
    if (strcmp(name, "MyGame_Player") == 0) return reinterpret_cast<uintptr_t>(&g_tiPlayer);
    if (strcmp(name, "MyGame_Hud") == 0) return reinterpret_cast<uintptr_t>(&g_tiHud);
    if (strcmp(name, "MyGame_PlayerState") == 0) return reinterpret_cast<uintptr_t>(&g_tiPlayerState);
    if (strcmp(name, "UnityEngine_Vector3") == 0) return reinterpret_cast<uintptr_t>(&g_tiVector3);
    return 0;
}
}

extern "C" uintptr_t Mock_TypeInfoSlot(const char* name) { return QueryTypeInfoSlot(name); }

extern "C" uintptr_t Mock_FnAddress(int idx)
{
    switch (idx)
    {
        case 0: return reinterpret_cast<uintptr_t>(&MockFn_A);
        case 1: return reinterpret_cast<uintptr_t>(&MockFn_B);
        case 2: return reinterpret_cast<uintptr_t>(&MockFn_C);
        case 3: return reinterpret_cast<uintptr_t>(&MockFn_D);
        case 4: return reinterpret_cast<uintptr_t>(&MockFn_E);
        case 5: return reinterpret_cast<uintptr_t>(&MockFn_F);
        case 6: return reinterpret_cast<uintptr_t>(&MockFn_G);
        case 7: return reinterpret_cast<uintptr_t>(&MockFn_H);
        default: return 0;
    }
}


extern "C" void* Mock_FindClass(const char* ns, const char* name)
{
    if (!ns || !name) return nullptr;
    for (auto& c : g_classStore)
    {
        if (c->ns == ns && c->name == name)
            return c.get();
    }
    return nullptr;
}

