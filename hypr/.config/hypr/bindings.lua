-- Personal keybinding overrides, loaded after Omarchy's defaults.
-- See current bindings: omarchy menu keybindings --print

-- Vim-style window focus on SUPER + H/J/K/L (arrow keys still work).
-- The displaced defaults move to SUPER + SHIFT + same letter.
o.bind("SUPER + H", "Focus on left window", hl.dsp.focus({ direction = "l" }))
o.rebind("SUPER + J", "Focus on below window", hl.dsp.focus({ direction = "d" }))
o.rebind("SUPER + K", "Focus on above window", hl.dsp.focus({ direction = "u" }))
o.rebind("SUPER + L", "Focus on right window", hl.dsp.focus({ direction = "r" }))
o.bind("SUPER + SHIFT + J", "Toggle window split", hl.dsp.layout("togglesplit"))
o.bind("SUPER + SHIFT + K", "Keybindings", "omarchy-menu-keybindings")
o.bind("SUPER + SHIFT + L", "Cycle workspace layout", "omarchy-hyprland-workspace-layout-toggle")

-- Email, new email and calendar open Outlook instead of Hey, and Teams
-- has its own key. All open in the personal (Default) Brave profile.
o.rebind("SUPER + SHIFT + E", "Email", "omarchy-launch-webapp 'https://outlook.cloud.microsoft/mail' --profile-directory=Default")
o.rebind("SUPER + SHIFT + ALT + E", "New email", "omarchy-launch-webapp 'https://outlook.cloud.microsoft/mail/deeplink/compose' --profile-directory=Default")
o.rebind("SUPER + SHIFT + C", "Calendar", "omarchy-launch-webapp 'https://outlook.cloud.microsoft/calendar' --profile-directory=Default")
o.bind("SUPER + SHIFT + ALT + T", "Teams", "omarchy-launch-webapp 'https://teams.cloud.microsoft' --profile-directory=Default")

-- Ohayo time tracker panel (the ohayo.panel shell plugin).
o.bind("SUPER + CTRL + Y", "Ohayo", "omarchy-shell ohayo toggle")
o.bind("SUPER + CTRL + G", "Korean", "omarchy-shell korean toggle")

-- Free the keys of apps that bootstrap.sh removes (OMARCHY_REMOVE and
-- OMARCHY_REMOVE_WEBAPPS). Keep this list in step with those.
hl.unbind("SUPER + SHIFT + O") -- Obsidian
hl.unbind("SUPER + SHIFT + S") -- Google Maps
hl.unbind("SUPER + SHIFT + X") -- X
hl.unbind("SUPER + SHIFT + ALT + X") -- X Post
hl.unbind("SUPER + SHIFT + ALT + G") -- WhatsApp
hl.unbind("SUPER + SHIFT + CTRL + G") -- Google Messages

-- Proton Mail and a new Proton message, in the personal (Default) Brave profile.
-- SUPER + SHIFT + P was Google Photos.
o.rebind("SUPER + SHIFT + P", "Proton Mail", "omarchy-launch-webapp 'https://mail.proton.me/' --profile-directory=Default")
o.bind("SUPER + SHIFT + ALT + P", "New Proton email", "omarchy-launch-webapp 'https://mail.proton.me/inbox/#mailto=mailto:' --profile-directory=Default")
