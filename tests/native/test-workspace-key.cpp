#include "HyprlandCompat.hpp"
#include <array>
#include <cassert>
#include <iostream>

struct LegacyWorkspace {
    int m_space = 56;
    int64_t m_id = -1337;
    std::string_view getConfigName() { return "name:project"; }
};
struct CurrentWorkspace {
    int space() { return 57; }
    std::optional<uint32_t> numberedID() { return std::nullopt; }
    std::string_view addressableName() { return "name:project"; }
};
struct LegacyWindow { bool m_isMapped = true; bool m_isFloating = false; };
struct LegacyLayer { bool m_mapped = false; };
struct CurrentView {
    bool mapped() { return false; }
    bool isFloating() { return true; }
};

int main() {
    auto* lua = luaL_newstate();
    assert(lua);
    const auto check = [&](std::optional<uint32_t> number, std::string_view name, bool expected) {
        const auto top = lua_gettop(lua);
        assert(TapeWorkspaceKey::matches(lua, -1, number, name) == expected);
        assert(lua_gettop(lua) == top); // Matching never changes the caller's stack.
    };
    lua_pushinteger(lua, 1);
    check(1, "1", true);
    check(2, "2", false); // Stale workspace after a monitor switch.
    check(std::nullopt, "special:scratchpad", false);
    lua_pop(lua, 1);

    lua_pushstring(lua, "special:scratchpad");
    check(std::nullopt, "special:scratchpad", true);
    check(std::nullopt, "special:notes", false);
    check(1, "1", false); // No fallback to the visible numbered workspace.
    lua_pop(lua, 1);

    lua_pushstring(lua, "name:project");
    check(7, "name:project", true);
    check(8, "name:other", false);
    lua_pop(lua, 1);

    for (const auto value : {-1LL, 4294967296LL}) {
        lua_pushinteger(lua, value);
        assert(!TapeWorkspaceKey::valid(lua, -1));
        check(UINT32_MAX, "4294967295", false); // No signed/unsigned aliasing.
        lua_pop(lua, 1);
    }
    lua_pushinteger(lua, UINT32_MAX);
    check(UINT32_MAX, "4294967295", true);
    lua_pop(lua, 1);

    lua_pushnumber(lua, 1.5);
    check(1, "1", false);
    lua_pop(lua, 1);
    lua_pushboolean(lua, true);
    check(1, "1", false);
    lua_pop(lua, 1);
    lua_pushnil(lua);
    check(std::nullopt, "special:scratchpad", false);
    lua_pop(lua, 1);
    lua_pushstring(lua, "");
    check(std::nullopt, "", false);
    lua_pop(lua, 1);
    constexpr char badName[] = "special:scratchpad\0suffix";
    lua_pushlstring(lua, badName, sizeof(badName) - 1);
    check(std::nullopt, std::string_view{badName, sizeof(badName) - 1}, false);
    lua_pop(lua, 1);

    LegacyWorkspace legacy;
    CurrentWorkspace current;
    LegacyWindow window;
    LegacyLayer layer;
    CurrentView view;
    assert(TapeCompat::space(&legacy) == 56);
    assert(TapeCompat::space(&current) == 57);
    assert(TapeCompat::mapped(&window));
    assert(!TapeCompat::mapped(&layer));
    assert(!TapeCompat::mapped(&view));
    assert(!TapeCompat::floating(&window));
    assert(TapeCompat::floating(&view));
    for (const auto id : std::array<int64_t, 6>{-1337, -99, 1, 4294967296LL, INT64_MAX, INT64_MIN}) {
        legacy.m_id = id;
        lua_pushinteger(lua, id);
        const int top = lua_gettop(lua);
        assert(TapeCompat::validWorkspaceKey<LegacyWorkspace*>(lua, -1));
        assert(TapeCompat::workspaceMatches(lua, -1, &legacy));
        assert(!TapeCompat::workspaceMatches(lua, -1, &current));
        assert(lua_gettop(lua) == top);
        lua_pop(lua, 1);
    }
    legacy.m_id = -1337;
    lua_pushinteger(lua, -99);
    assert(!TapeCompat::workspaceMatches(lua, -1, &legacy));
    assert(!TapeCompat::validWorkspaceKey<CurrentWorkspace*>(lua, -1));
    lua_pop(lua, 1);
    lua_pushstring(lua, "name:project");
    assert(TapeCompat::workspaceMatches(lua, -1, &legacy));
    assert(TapeCompat::workspaceMatches(lua, -1, &current));
    lua_pop(lua, 1);
    lua_pushstring(lua, "-1337");
    assert(!TapeCompat::workspaceMatches(lua, -1, &legacy));
    lua_pop(lua, 1);
    lua_pushnumber(lua, -1337.5);
    assert(!TapeCompat::validWorkspaceKey<LegacyWorkspace*>(lua, -1));
    lua_pop(lua, 1);
    lua_pushlstring(lua, badName, sizeof(badName) - 1);
    assert(!TapeCompat::validWorkspaceKey<LegacyWorkspace*>(lua, -1));
    lua_pop(lua, 1);
    assert(lua_gettop(lua) == 0);
    lua_close(lua);
    std::cout << "workspace-key identity and rejection checks passed\n";
}
