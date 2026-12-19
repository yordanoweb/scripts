#!/bin/sh

(sleep 1 && xinput --set-prop "YICHIP Wireless Device Mouse" 'libinput Accel Speed' 0.75) &
(sleep 1 && xinput --set-prop "SYNA329F:00 06CB:CE17 Touchpad" 'libinput Accel Speed' 0.75) &

# Sync environment variables with systemd and D-Bus
export DISPLAY=:0
export XAUTHORITY=$HOME/.Xauthority
export XDG_CURRENT_DESKTOP=openbox
export XDG_SESSION_DESKTOP=openbox

# 2. Deactivate orphan services
systemctl --user stop xdg-desktop-portal xdg-desktop-portal-gtk 2>/dev/null

# 3. Inject all the environment into systemd and D-Bus
systemctl --user import-environment DISPLAY XAUTHORITY XDG_CURRENT_DESKTOP XDG_SESSION_DESKTOP
dbus-update-activation-environment --systemd --all

# 4. Launch background portal services with environment variables
(
    sleep 2
    # Launch GTK backend with correct icon theme
    GTK_THEME="Arc-Dark" XDG_DATA_DIRS="/usr/local/share:/usr/share" /usr/lib/xdg-desktop-portal-gtk -r &
    sleep 1
    # Launch browser bound backend
    /usr/lib/xdg-desktop-portal -r &
) &

numlockx on &

# USB Mouse Speed
(sleep 1 && xinput --set-prop "YICHIP Wireless Device Mouse" 'libinput Accel Speed' 0.75) &
# Touchpad Speed
(sleep 1 && xinput --set-prop "SYNA329F:00 06CB:CE17 Touchpad" 'libinput Accel Speed' 0.75) &

parcellite &

/home/user/.screenlayout/my-layout.sh

# (sleep 1 && feh --no-fehbg --bg-fill '/home/user/Pictures/wallpapers/aksenapati_snow_mountain.jpg') &
(sleep 1 && feh --no-fehbg --bg-fill '/home/user/Pictures/wallpapers/bible/1129786.jpg' --bg-fill '/home/user/Pictures/wallpapers/bible/2366150.jpg') &

# Values
CURSOR_THEME="Pear"
CURSOR_SIZE=64
TERM_FONT_SIZE=17

# xsetroot -xcf /usr/share/icons/$CURSOR_THEME/cursors/left_ptr $CURSOR_SIZE &
# xfconf-query -c xsettings -p /Gtk/CursorThemeName -s $CURSOR_THEME
# xfconf-query -c xsettings -p /Gtk/CursorThemeSize -s $CURSOR_SIZE

# (sleep 1 && bspterm --command /home/user/bin/tmux_wins -o font.size=$TERM_FONT_SIZE) &
(sleep 1 && kitty /home/user/bin/tmux_wins) &
# (sleep 1 && kitty /home/user/bin/screen_windows) &

setxkbmap -layout us -variant altgr-intl
