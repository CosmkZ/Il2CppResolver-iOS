import json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")
LOG = open(os.path.join(HERE, "run.log")).read()
BASE = int(re.search(r"^BASE=([0-9a-f]+)$", LOG, re.M).group(1), 16)
FN = {int(m.group(1)): int(m.group(2), 16) for m in re.finditer(r"^FNADDR (\d+)=([0-9a-f]+)$", LOG, re.M)}
RSLOT = {m.group(1): int(m.group(2), 16) for m in re.finditer(r"^RSLOT (\w+)=([0-9a-f]+)$", LOG, re.M)}
errors = []
def check(cond, msg):
    if not cond:
        errors.append(msg)
    return cond

dump = open(os.path.join(OUT, "dump.cs")).read()
log = open(os.path.join(OUT, "dump.log")).read()
script = json.load(open(os.path.join(OUT, "script.json")))
il2cpp_h = open(os.path.join(OUT, "il2cpp.h")).read()
typeinfos = open(os.path.join(OUT, "TypeInfos.h")).read()
staticclasses = open(os.path.join(OUT, "StaticClasses.h")).read()
ida = open(os.path.join(OUT, "ida_py3.py")).read()
strlit = json.load(open(os.path.join(OUT, "stringliteral.json")))

# ---- dump.cs expectations ------------------------------------------------
expected_dump = [
    "// Image 0: Assembly-CSharp.dll",
    "// Image 1: UnityEngine.CoreModule.dll",
    "// Image 2: mscorlib.dll",
    "// Image 3: GameLogic.dll",
    "// Dll : Assembly-CSharp.dll",
    "// Namespace: MyGame",
    "public interface IDamageable",
    "public enum PlayerState",
    "public int value__; // 0x0",
    "public const int Idle = 0;",
    "public const int Run = 1;",
    "public const int Dead = 2;",
    "public struct Point",
    "public float X; // 0x0",
    "public float Y; // 0x4",
    "public int Tag; // 0x8",
    "public class Player : UnityEngine.MonoBehaviour, MyGame.IDamageable",
    "public int hp; // 0x10",
    "private int maxHp; // 0x14",
    "public string name; // 0x18",
    "public UnityEngine.Vector3 position; // 0x20",
    "public UnityEngine.Vector3 velocity; // 0x2c",
    "public MyGame.Player target; // 0x38",
    "public System.Collections.Generic.List<T0> enemyList; // 0x40",
    "public static int InstanceCount; // 0x0",
    "public static string DefaultName; // 0x8",
    "public const int MaxLevel = 100;",
    'public const string Title = "Hero";',
    "public int Hp { get; set; }",
    "public bool IsDead { get; }",
    "public event System.Action OnDeath; // add; remove;",
    "public void TakeDamage(int damage, out float scale) { }",
    "public bool Heal(int amount) { }",
    "public int get_Hp() { }",
    "public void set_Hp(int value) { }",
    "public bool get_IsDead() { }",
    "public static MyGame.Player FindPlayer(string name, out MyGame.Player result) { }",
    "public bool TryGetScale(in float scale, out float result) { }",
    "public UnityEngine.Vector3 GetPosition() { }",
    "public void add_OnDeath(System.Action handler) { }",
    "public void remove_OnDeath(System.Action handler) { }",
    "public abstract override void AbstractNoCode() { }",
    "public class Outer",
    "public MyGame.Outer.Inner inner; // 0x10",
    "public sealed class Outer.Inner",
    "public MyGame.Outer owner; // 0x10",
    "public int bonus; // 0x18",
    "public int Ping() { }",
    "public class Box<T0>",
    "public T Value; // 0x10",
    "public T Get() { }",
    "public struct Vector3",
    "public float z; // 0x8",
    "public class Hud : UnityEngine.MonoBehaviour",
    "public MyGame.Player player; // 0x10",
    "public bool enabled; // 0x18",
    "public string[] names; // 0x20",
    "public void Show(string text) { }",
]
for line in expected_dump:
    check(line in dump, f"dump.cs missing: {line}")

# RVA / VA consistency and count.
rvas = re.findall(r"// RVA: 0x([0-9a-f]+) VA: 0x([0-9a-f]+)", dump)
check(len(rvas) == 13, f"expected 13 RVA lines, got {len(rvas)}")
for r, v in rvas:
    check(int(v, 16) == BASE + int(r, 16), f"RVA/VA mismatch: rva={r} va={v} base={BASE:x}")
check("// RVA: -1 Offset: -1" in dump, "missing no-code RVA marker")
check("public abstract override void AbstractNoCode() { }" in dump, "abstract method missing")

# Per-assembly split must match dump.cs contents.
asm_dir = os.path.join(OUT, "Assembly")
asm_files = sorted(os.listdir(asm_dir))
check(asm_files == ["Assembly-CSharp.dll.cs", "GameLogic.dll.cs", "UnityEngine.CoreModule.dll.cs", "mscorlib.dll.cs"],
      f"assembly files mismatch: {asm_files}")
for f in asm_files:
    text = open(os.path.join(asm_dir, f)).read()
    # every class text from the per-assembly file must exist in dump.cs
    for block in re.split(r"\n// Namespace: ", text)[1:]:
        check(("// Namespace: " + block) in dump, f"{f}: class block missing from dump.cs: {block[:40]!r}")

# ---- script.json ----------------------------------------------------------
check(list(script.keys()) == ["ScriptMethod", "ScriptString", "ScriptMetadata", "ScriptMetadataMethod", "Addresses"],
      f"script.json keys: {list(script.keys())}")
by_name = {}
for m in script["ScriptMethod"]:
    by_name.setdefault(m["Name"], []).append(m)

expected_methods = {
    "MyGame.Player$$TakeDamage": 0,
    "MyGame.Player$$Heal": 1,
    "MyGame.Player$$get_Hp": 2,
    "MyGame.Player$$set_Hp": 3,
    "MyGame.Player$$get_IsDead": 4,
    "MyGame.Player$$FindPlayer": 5,
    "MyGame.Player$$TryGetScale": 6,
    "MyGame.Player$$GetPosition": 7,
    "MyGame.Player$$add_OnDeath": 0,
    "MyGame.Player$$remove_OnDeath": 1,
    "MyGame.Outer.Inner$$Ping": 2,
    "MyGame.Box<T0>$$Get": 3,
    "MyGame.Hud$$Show": 7,
}
check(len(script["ScriptMethod"]) == len(expected_methods), f"ScriptMethod count {len(script['ScriptMethod'])}")
check("MyGame.Player$$AbstractNoCode" not in by_name, "abstract method must not be in script.json")
for name, idx in expected_methods.items():
    check(name in by_name, f"script.json missing method {name}")
    if name in by_name:
        check(by_name[name][0]["Address"] == FN[idx], f"{name}: address {by_name[name][0]['Address']} != {FN[idx]}")
check(by_name.get("MyGame.Player$$TakeDamage", [{}])[0].get("Signature") ==
      "void MyGame_Player__TakeDamage (void* __this, int damage, float* scale, const MethodInfo* method);",
      "TakeDamage signature mismatch: " + str(by_name.get("MyGame.Player$$TakeDamage")))
check(by_name.get("MyGame.Player$$Heal", [{}])[0].get("Signature") ==
      "unsigned char MyGame_Player__Heal (void* __this, int amount, const MethodInfo* method);",
      "Heal signature mismatch: " + str(by_name.get("MyGame.Player$$Heal")))
check(by_name.get("MyGame.Player$$FindPlayer", [{}])[0].get("Signature") ==
      "void* MyGame_Player__FindPlayer (Il2CppString* name, void** result, const MethodInfo* method);",
      "FindPlayer signature mismatch: " + str(by_name.get("MyGame.Player$$FindPlayer")))
check(by_name.get("MyGame.Player$$TakeDamage", [{}])[0].get("TypeSignature") == "viiii", "TypeSignature TakeDamage")
check(by_name.get("MyGame.Player$$FindPlayer", [{}])[0].get("TypeSignature") == "iiii", "TypeSignature FindPlayer")
check(by_name.get("MyGame.Player$$Heal", [{}])[0].get("TypeSignature") == "iiii", "TypeSignature Heal")
check(script["Addresses"] == sorted(set(FN.values())), f"Addresses mismatch: {script['Addresses']} vs {sorted(set(FN.values()))}")
check(strlit == [], "stringliteral.json must be []")

# ---- il2cpp.h -------------------------------------------------------------
for s in ["typedef struct Il2CppObject", "typedef struct Il2CppString", "typedef struct MethodInfo",
          "struct MyGame_Player_Fields", "int hp; // 0x10", "unsigned char position[12]; // 0x20 (UnityEngine.Vector3)",
          "struct MyGame_Point_Fields", "int Tag; // 0x8", "struct UnityEngine_Vector3_Fields",
          "struct MyGame_Outer_Inner_Fields", "struct MyGame_Player_StaticFields", "Il2CppString* DefaultName; // 0x8",
          "struct MyGame_Hud_Fields", "unsigned char enabled; // 0x18", "void* names; // 0x20"]:
    check(s in il2cpp_h, f"il2cpp.h missing: {s}")

# ---- TypeInfos.h ----------------------------------------------------------
ti = dict(re.findall(r"constexpr uintptr_t (\w+)_TypeInfo = 0x([0-9a-f]+);", typeinfos))
check(set(ti) == set(RSLOT), f"TypeInfos names {sorted(ti)} vs slots {sorted(RSLOT)}")
for name, rva in ti.items():
    # each emitted slot must be a real data slot holding a class pointer; the
    # test binary verified the stored value in gen_main (TYPEINFO_OK=1).
    check(0 < int(rva, 16) < 0x800000, f"TypeInfos {name} rva out of range: {rva}")
check("Matched 4 of 26 dumped classes." in typeinfos, "TypeInfos summary wrong")
check("TYPEINFO_OK=1" in LOG, "gen_main TypeInfo slot verification failed")
check("STANDALONE_SAME=1" in LOG, "standalone outputs differ")

# ---- StaticClasses.h ------------------------------------------------------
for s in ["#ifndef ASURA_GET_CACHED_CLASS_TEMPLATE_DEFINED",
          'inline Il2CppClass* MyGame_Player() { return GetCachedClass<"Assembly-CSharp.dll", "MyGame", "Player">(); }',
          'inline Il2CppClass* MyGame_Outer_Inner() { return GetCachedClass<"Assembly-CSharp.dll", "MyGame", "Outer.Inner">(); }',
          'inline Il2CppClass* MyGame_Box_1() { return GetCachedClass<"Assembly-CSharp.dll", "MyGame", "Box`1">(); }',
          'inline Il2CppClass* MyGame_Hud() { return GetCachedClass<"GameLogic.dll", "MyGame", "Hud">(); }',
          "UnityClass::FindByFullName(Assembly.Chars, FullName.c_str())"]:
    check(s in staticclasses, f"StaticClasses.h missing: {s}")
check(staticclasses.count("inline Il2CppClass* ") == 26 + 2, f"StaticClasses count: {staticclasses.count('inline Il2CppClass* ')}")

# ---- misc -----------------------------------------------------------------
for s in ["fields=28", "methods=14", "properties=2", "events=1", "scriptMethods=13", "errors=0"]:
    check(s in log, f"dump.log missing: {s}")
check("parse_decls" in ida and "apply_type" in ida and "make_function" in ida, "ida_py3.py content")

if errors:
    print("VERIFY FAILED:")
    for e in errors:
        print(" -", e)
    sys.exit(1)
print("VERIFY OK: dump.cs / Assembly / script.json / il2cpp.h / TypeInfos.h / StaticClasses.h / stringliteral.json / dump.log all match expectations")
