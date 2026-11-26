# Пути пользователя: глобальные npm-пакеты dev ставит без root в ~/.npm-global, pipx/uv — в ~/.local
if [ "$(id -u)" -ne 0 ]; then
  export NPM_CONFIG_PREFIX="$HOME/.npm-global"
  case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$PATH" ;; esac
  export PATH
  export XDG_RUNTIME_DIR="/run/user/$(id -u)"
fi
export NPM_CONFIG_UPDATE_NOTIFIER=false
export LANG="${LANG:-en_US.UTF-8}"
