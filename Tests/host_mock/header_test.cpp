#include "out/il2cpp.h"
#include <cstddef>
#include <cstdio>

static_assert(offsetof(MyGame_Player_Fields, hp) == 0x10, "hp");
static_assert(offsetof(MyGame_Player_Fields, maxHp) == 0x14, "maxHp");
static_assert(offsetof(MyGame_Player_Fields, name) == 0x18, "name");
static_assert(offsetof(MyGame_Player_Fields, position) == 0x20, "position");
static_assert(offsetof(MyGame_Player_Fields, velocity) == 0x2c, "velocity");
static_assert(offsetof(MyGame_Player_Fields, target) == 0x38, "target");
static_assert(offsetof(MyGame_Player_Fields, enemyList) == 0x40, "enemyList");
static_assert(sizeof(MyGame_Player_Fields) == 0x48, "Player size");
static_assert(offsetof(MyGame_Point_Fields, X) == 0x0, "Point.X");
static_assert(offsetof(MyGame_Point_Fields, Y) == 0x4, "Point.Y");
static_assert(offsetof(MyGame_Point_Fields, Tag) == 0x8, "Point.Tag");
static_assert(sizeof(MyGame_Point_Fields) == 12, "Point size");
static_assert(offsetof(MyGame_Outer_Inner_Fields, owner) == 0x10, "Inner.owner");
static_assert(offsetof(MyGame_Outer_Inner_Fields, bonus) == 0x18, "Inner.bonus");
static_assert(sizeof(MyGame_Outer_Inner_Fields) == 0x20, "Inner size");
static_assert(offsetof(MyGame_Hud_Fields, player) == 0x10, "Hud.player");
static_assert(offsetof(MyGame_Hud_Fields, enabled) == 0x18, "Hud.enabled");
static_assert(offsetof(MyGame_Hud_Fields, names) == 0x20, "Hud.names");
static_assert(sizeof(MyGame_Hud_Fields) == 0x28, "Hud size");
static_assert(offsetof(MyGame_Player_StaticFields, InstanceCount) == 0x0, "static InstanceCount");
static_assert(offsetof(MyGame_Player_StaticFields, DefaultName) == 0x8, "static DefaultName");
static_assert(sizeof(MyGame_Player_StaticFields) == 0x10, "static size");
static_assert(sizeof(UnityEngine_Vector3_Fields) == 12, "Vector3 size");
static_assert(offsetof(UnityEngine_Vector3_Fields, z) == 8, "Vector3.z");
static_assert(offsetof(MyGame_Box_1_Fields, Value) == 0x10, "Box.Value");

int main()
{
    printf("il2cpp.h layout checks passed\n");
    return 0;
}
