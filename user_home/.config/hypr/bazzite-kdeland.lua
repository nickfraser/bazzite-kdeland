-- Image integration for a KDE Plasma and Hyprland session.
-- Loaded by hyprland.lua on nick-bazzite-razer.

hl.env("GDK_BACKEND", "wayland,x11,*")
hl.env("MOZ_ENABLE_WAYLAND", "1")
hl.env("QT_QPA_PLATFORMTHEME", "kde")
hl.env("XDG_MENU_PREFIX", "plasma-")

hl.on("hyprland.start", function()
    -- Provide graphical authorization prompts for pkexec applications.
    hl.exec_cmd("systemctl --user start plasma-polkit-agent.service")

    -- This session path does not activate graphical-session.target. Give systemd
    -- and D-Bus the Hyprland environment before restarting the portal service.
    hl.exec_cmd("sh -lc 'systemctl --user import-environment DISPLAY WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XDG_MENU_PREFIX && dbus-update-activation-environment --systemd DISPLAY WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XDG_MENU_PREFIX && systemctl --user reset-failed xdg-desktop-portal.service && systemctl --user restart xdg-desktop-portal.service'")
end)
