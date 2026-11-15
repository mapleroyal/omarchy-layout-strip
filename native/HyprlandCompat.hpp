#pragma once

#include "WorkspaceKey.hpp"

// Keep one bridge implementation for Hyprland's 0.56 public fields and 0.57
// accessors. Header/API selection never relaxes the exact runtime ABI guard.
namespace TapeCompat {
template <typename Pointer>
auto space(const Pointer& workspace) {
    if constexpr (requires { workspace->space(); })
        return workspace->space();
    else
        return workspace->m_space;
}

template <typename Pointer>
bool mapped(const Pointer& view) {
    if constexpr (requires { view->mapped(); })
        return view->mapped();
    else if constexpr (requires { view->m_isMapped; })
        return view->m_isMapped;
    else
        return view->m_mapped;
}

template <typename Pointer>
bool floating(const Pointer& window) {
    if constexpr (requires { window->isFloating(); })
        return window->isFloating();
    else
        return window->m_isFloating;
}

template <typename Pointer>
bool validWorkspaceKey(lua_State* lua, int index) {
    if constexpr (requires(Pointer workspace) { workspace->numberedID(); workspace->addressableName(); })
        return TapeWorkspaceKey::valid(lua, index);
    else
        return TapeWorkspaceKey::validLegacy(lua, index);
}

template <typename Pointer>
bool workspaceMatches(lua_State* lua, int index, const Pointer& workspace) {
    if constexpr (requires { workspace->numberedID(); workspace->addressableName(); })
        return TapeWorkspaceKey::matches(lua, index, workspace->numberedID(), workspace->addressableName());
    else
        return TapeWorkspaceKey::matchesLegacy(lua, index, workspace->m_id, workspace->getConfigName());
}
}
