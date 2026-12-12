# Пути к Flutter, Android SDK и Java (как в finance-employees). Подключается остальными скриптами.
for d in "$HOME/.local/opt/flutter/bin" "$HOME/.local/bin"; do [ -d "$d" ] && PATH="$d:$PATH"; done
[ -d "$HOME/.local/opt/jdk" ] && export JAVA_HOME="$HOME/.local/opt/jdk" && PATH="$JAVA_HOME/bin:$PATH"
if [ -d "$HOME/.local/opt/android-sdk" ]; then
  export ANDROID_HOME="$HOME/.local/opt/android-sdk" ANDROID_SDK_ROOT="$HOME/.local/opt/android-sdk"
  PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
fi
export PATH
# IP этого компьютера в локальной сети — его приложение использует как адрес сервера
lan_ip() {
  python3 -c 'import socket;s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.connect(("10.255.255.255",1));print(s.getsockname()[0])' 2>/dev/null || echo 127.0.0.1
}
