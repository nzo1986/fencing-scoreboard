cat << 'EOF' > ~/ripara_kiosk.sh
#!/bin/bash
set -e

APP_DIR="/home/pi/fencing_scoreboard"
LOG_FILE="/home/pi/kiosk.log"

echo "=== [1/5] Ripristino pacchetti di sistema Xorg, Audio e Chromium ==="
sudo apt-get update
sudo apt-get install --reinstall -y --no-install-recommends \
    xserver-xorg-core \
    xserver-xorg-video-fbdev \
    xserver-xorg-input-libinput \
    x11-xserver-utils \
    xinit \
    openbox \
    libpulse0 \
    libpulsedsp \
    libgbm1 \
    libinput10 \
    chromium \
    unclutter \
    xdotool \
    curl \
    python3-venv \
    python3-pip

[ -x /usr/lib/xorg/Xorg ] || sudo ln -sf "$(which Xorg)" /usr/lib/xorg/Xorg
echo "allowed_users=anybody" | sudo tee /etc/X11/Xwrapper.config >/dev/null

echo "=== [2/5] Ripristino ambiente virtuale Python (venv) ==="
cd "$APP_DIR"
if ! "$APP_DIR/venv/bin/python" -c "import flask, flask_socketio, requests" 2>/dev/null; then
    rm -rf "$APP_DIR/venv"
    python3 -m venv "$APP_DIR/venv"
    "$APP_DIR/venv/bin/pip" install --upgrade pip
    [ -f "$APP_DIR/requirements.txt" ] && "$APP_DIR/venv/bin/pip" install -r "$APP_DIR/requirements.txt"
    "$APP_DIR/venv/bin/pip" install Flask Flask-SocketIO requests werkzeug simple-websocket
fi

echo "=== [3/5] Scrittura run_kiosk.sh (1920x1080 orizzontale + SwiftShader) ==="
cat << 'KIOSK' > "$APP_DIR/run_kiosk.sh"
#!/bin/bash
export DISPLAY=:0
LOG_FILE="/home/pi/kiosk.log"
APP_DIR="/home/pi/fencing_scoreboard"

xset s off 2>/dev/null || true
xset -dpms 2>/dev/null || true
xset s noblank 2>/dev/null || true
xrandr --output HDMI-1 --mode 1920x1080 --rotate normal 2>/dev/null || true

unclutter -idle 0.5 -root &
openbox-session &

pkill -f 'python.*app.py' 2>/dev/null || true
pkill -f 'chromium' 2>/dev/null || true
sleep 0.5

cd "$APP_DIR" || exit 1
"$APP_DIR/venv/bin/python" "$APP_DIR/app.py" >> "$LOG_FILE" 2>&1 &
SERVER_PID=$!

for i in $(seq 1 40); do
    if curl -s http://127.0.0.1:5000 >/dev/null 2>&1; then
        break
    fi
    sleep 0.5
done

mkdir -p /home/pi/.config/chromium/Default
sed -i 's/"exited_cleanly":false/"exited_cleanly":true/' /home/pi/.config/chromium/Default/Preferences 2>/dev/null || true
sed -i 's/"exit_type":"Crashed"/"exit_type":"Normal"/' /home/pi/.config/chromium/Default/Preferences 2>/dev/null || true

chromium \
  --kiosk \
  --start-fullscreen \
  --window-position=0,0 \
  --window-size=1920,1080 \
  --disable-gpu \
  --use-gl=angle \
  --use-angle=swiftshader \
  --noerrdialogs \
  --disable-infobars \
  --disable-translate \
  --disable-features=Translate,TranslateUI,OptimizationHints,MediaRouter \
  --no-first-run \
  --disable-session-crashed-bubble \
  --disable-restore-session-state \
  --autoplay-policy=no-user-gesture-required \
  --check-for-update-interval=31536000 \
  "http://127.0.0.1:5000/pannello" >> "$LOG_FILE" 2>&1 &

sleep 6
command -v xdotool >/dev/null 2>&1 && xdotool mousemove 10 10 click 1

wait $SERVER_PID
KIOSK
chmod +x "$APP_DIR/run_kiosk.sh"

echo "=== [4/5] Configurazione ~/.xinitrc e autostart tty1 ==="
printf '#!/bin/sh\nexec /home/pi/fencing_scoreboard/run_kiosk.sh\n' > /home/pi/.xinitrc
chmod +x /home/pi/.xinitrc

grep -q 'startx' /home/pi/.bashrc || cat << 'BASHRC' >> /home/pi/.bashrc

# Avvio automatico Kiosk Scherma su tty1
if [ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ]; then
    startx
fi
BASHRC

echo "=== [5/5] Verifica finale ==="
[ -x /usr/lib/xorg/Xorg ] && echo "OK: Xorg presente"
"$APP_DIR/venv/bin/python" -c "import flask, flask_socketio, requests; print('OK: Librerie Python presenti')"
echo "Ripristino completato con successo!"
EOF
chmod +x ~/ripara_kiosk.sh && bash ~/ripara_kiosk.sh
