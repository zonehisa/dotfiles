# ============================================
# 環境変数
# ============================================
export LANG=ja_JP.UTF-8
export LC_ALL=ja_JP.UTF-8
export LESSCHARSET=utf-8
export EDITOR=nvim
export ZENO_HOME=~/.config/zeno
export ZENO_GIT_CAT="bat --color=always"
export ZENO_DISABLE_SOCK=1

# ============================================
# PATH設定
# ============================================
# Homebrew の標準パスを先に通して brew / starship を解決可能にする
if [[ "$OSTYPE" == "darwin"* ]]; then
    [[ -d /opt/homebrew/bin ]] && export PATH="/opt/homebrew/bin:$PATH"
    [[ -d /opt/homebrew/sbin ]] && export PATH="/opt/homebrew/sbin:$PATH"
fi

# Homebrew（macOS / Linuxbrew）
if command -v brew >/dev/null 2>&1; then
    eval "$("$(command -v brew)" shellenv)"
fi

# pyenv（shims を即時通し、pyenv 本体の初期化は初回実行時に遅延）
export PYENV_ROOT="$HOME/.pyenv"
export PATH="$PYENV_ROOT/shims:$PYENV_ROOT/bin:$PATH"
if command -v pyenv >/dev/null 2>&1; then
  pyenv() {
    unfunction pyenv
    eval "$(command pyenv init - zsh)"
    pyenv "$@"
  }
fi

# NVM（既定バージョンの bin を即時通し、nvm 本体は初回実行時に遅延ロード）
export NVM_DIR="$HOME/.nvm"
if [[ -r "$NVM_DIR/alias/default" ]]; then
  _nvm_default="$(<"$NVM_DIR/alias/default")"
  _nvm_default="${_nvm_default//[[:space:]]/}"
  if [[ -d "$NVM_DIR/versions/node/${_nvm_default}/bin" ]]; then
    export PATH="$NVM_DIR/versions/node/${_nvm_default}/bin:$PATH"
  elif [[ -d "$NVM_DIR/versions/node/v${_nvm_default}/bin" ]]; then
    export PATH="$NVM_DIR/versions/node/v${_nvm_default}/bin:$PATH"
  fi
  unset _nvm_default
fi
nvm() {
  unfunction nvm
  if [[ -s "$NVM_DIR/nvm.sh" ]]; then
    \. "$NVM_DIR/nvm.sh"
  elif [[ -s "/opt/homebrew/opt/nvm/nvm.sh" ]]; then
    \. "/opt/homebrew/opt/nvm/nvm.sh"
  elif [[ -s "/usr/share/nvm/init-nvm.sh" ]]; then
    \. "/usr/share/nvm/init-nvm.sh"
  fi
  if [[ -s "$NVM_DIR/bash_completion" ]]; then
    \. "$NVM_DIR/bash_completion"
  elif [[ -s "/opt/homebrew/opt/nvm/etc/bash_completion.d/nvm" ]]; then
    \. "/opt/homebrew/opt/nvm/etc/bash_completion.d/nvm"
  fi
  nvm "$@"
}

# Antigravity
export PATH="$HOME/.antigravity/antigravity/bin:$PATH"

# ユーザー固有
export PATH="$HOME/dotfiles/bin:$PATH"
export PATH="$HOME/bin:$PATH"
export PATH="$HOME/.local/bin:$PATH"
export PATH="/usr/local/bin:$PATH"
if [[ "$OSTYPE" == "darwin"* ]] && [[ -S "$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock" ]]; then
  export SSH_AUTH_SOCK="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
fi

# npm（Sandbox内でnpm scriptsを無効化）
export npm_config_ignore_scripts=true

# PATH重複を削除
typeset -U path

# ============================================
# 履歴設定
# ============================================
HISTFILE=~/.zsh_history
HISTSIZE=100000
SAVEHIST=100000

# ============================================
# zsh オプション
# ============================================
# ディレクトリ移動
setopt AUTO_CD              # ディレクトリ名だけで移動
setopt AUTO_PUSHD           # cd時にディレクトリスタックに自動追加
setopt PUSHD_IGNORE_DUPS    # 重複したディレクトリは追加しない
setopt PUSHD_SILENT         # pushdとpopdの表示を抑制

# 履歴
setopt HIST_IGNORE_DUPS     # 重複する履歴を保存しない
setopt HIST_IGNORE_SPACE    # スペースで始まるコマンドは履歴に残さない
setopt HIST_IGNORE_ALL_DUPS # 古い重複を削除
setopt HIST_FIND_NO_DUPS    # 履歴検索で重複を表示しない
setopt HIST_SAVE_NO_DUPS    # 保存時に重複を削除
setopt SHARE_HISTORY        # 複数ターミナル間で履歴を共有
setopt HIST_REDUCE_BLANKS   # 余分な空白を削除
setopt EXTENDED_HISTORY     # 実行時刻と実行時間を記録

# 補完
setopt AUTO_MENU            # Tab連打で補完候補を順に表示
setopt AUTO_PARAM_SLASH     # ディレクトリ補完で末尾に/を自動追加
setopt COMPLETE_IN_WORD     # カーソル位置でも補完
setopt ALWAYS_TO_END        # 補完後カーソルを末尾へ

# その他
setopt CORRECT              # コマンドのスペル修正
setopt NO_BEEP              # ビープ音を消す
setopt INTERACTIVE_COMMENTS # コマンドラインでも#以降をコメント扱い

# プロンプト
unsetopt PROMPT_SP
export PROMPT_EOL_MARK=""

# 対話シェル判定
is_interactive_shell() {
    [[ -o interactive ]]
}

has_tty() {
    [[ -t 0 && -t 1 ]]
}

# ============================================
# キーバインド（基本）
# ============================================
if is_interactive_shell && has_tty; then
    # ↑↓キーで prefix 履歴検索
    bindkey '^[[A' history-beginning-search-backward
    bindkey '^[[B' history-beginning-search-forward

    # Ctrl-X Ctrl-E で現在のコマンドラインを nvim で編集
    autoload -Uz edit-command-line
    zle -N edit-command-line
    bindkey '^X^E' edit-command-line
fi

# ============================================
# エイリアス - 基本
# ============================================
# エディタ
alias vim='nvim'
alias vi='nvim'

# ディレクトリ移動
alias ..='cd ..'
alias ...='../..'
alias ....='../../..'
alias .....='../../../..'

# ls系
if [[ "$OSTYPE" == "darwin"* ]]; then
    alias ls='ls -G'
else
    alias ls='ls --color=auto'
fi
alias l='ls -lah'
alias la='ls -lAh'
alias ll='ls -lh'
alias lsa='ls -lah'

# grep
alias grep='grep --color=auto'
alias egrep='grep -E --color=auto'
alias fgrep='grep -F --color=auto'

# 安全対策
alias rm='rm -i'
alias cp='cp -i'
alias mv='mv -i'

# その他
alias md='mkdir -p'

# ============================================
# エイリアス - Git
# ============================================
# 基本
alias g='git'
alias gst='git status'
alias gss='git status --short'
alias gsb='git status --short --branch'

# Add
alias ga='git add'
alias gaa='git add --all'
alias gau='git add --update'
alias gapa='git add --patch'

# Commit
alias gc='git commit --verbose'
alias gc!='git commit --verbose --amend'
alias gcmsg='git commit --message'
alias gcam='git commit --all --message'
alias gca='git commit --verbose --all'
alias gca!='git commit --verbose --all --amend'
alias gcan!='git commit --verbose --all --no-edit --amend'
alias gcn='git commit --verbose --no-edit'

# Checkout/Switch
alias gco='git checkout'
alias gcb='git checkout -b'
alias gcm='git checkout main'
alias gsw='git switch'
alias gswc='git switch --create'
alias gswm='git switch main'

# Branch
alias gb='git branch'
alias gba='git branch --all'
alias gbd='git branch --delete'
alias gbD='git branch --delete --force'
alias gbm='git branch --move'

# Diff
alias gd='git diff'
alias gdca='git diff --cached'
alias gds='git diff --staged'
alias gdw='git diff --word-diff'

# Log
alias glog='git log --oneline --decorate --graph'
alias gloga='git log --oneline --decorate --graph --all'
alias glo='git log --oneline --decorate'
alias glol='git log --graph --pretty="%Cred%h%Creset -%C(auto)%d%Creset %s %Cgreen(%ar) %C(bold blue)<%an>%Creset"'
alias glola='git log --graph --pretty="%Cred%h%Creset -%C(auto)%d%Creset %s %Cgreen(%ar) %C(bold blue)<%an>%Creset" --all'
alias glg='git log --stat'
alias glgg='git log --graph'

# Fetch/Pull/Push
alias gf='git fetch'
alias gfa='git fetch --all --tags --prune'
alias gl='git pull'
alias gp='git push'
alias gpr='git pull --rebase'
alias gpra='git pull --rebase --autostash'
alias gpsup='git push --set-upstream origin $(git branch --show-current)'
alias gpf='git push --force-with-lease'
alias gpf!='git push --force'

# Stash
alias gsta='git stash push'
alias gstaa='git stash apply'
alias gstp='git stash pop'
alias gstl='git stash list'
alias gstd='git stash drop'
alias gstc='git stash clear'

# Merge/Rebase
alias gm='git merge'
alias gma='git merge --abort'
alias grb='git rebase'
alias grbi='git rebase --interactive'
alias grba='git rebase --abort'
alias grbc='git rebase --continue'

# Remote
alias gr='git remote'
alias grv='git remote --verbose'
alias gra='git remote add'

# Reset/Restore
alias grh='git reset'
alias grhh='git reset --hard'
alias grhs='git reset --soft'
alias grs='git restore'
alias grst='git restore --staged'

# その他
alias gwip='git add -A; git rm $(git ls-files --deleted) 2> /dev/null; git commit --no-verify --no-gpg-sign --message "--wip-- [skip ci]"'
alias grt='cd "$(git rev-parse --show-toplevel || echo .)"'
alias gclean='git clean --interactive -d'

# ============================================
# エイリアス - Docker
# ============================================
alias d='docker'
alias dc='docker compose'
alias dps='docker ps'
alias dpsa='docker ps -a'
alias dimg='docker images'
alias dlog='docker logs'
alias dlogf='docker logs -f'
alias dex='docker exec -it'
alias dstop='docker stop'
alias drm='docker rm'
alias drmi='docker rmi'

# ============================================
# エイリアス - Laravel/PHP
# ============================================
alias sail='./vendor/bin/sail'
alias sa='sail artisan'
alias sac='sail artisan cache:clear'
alias sam='sail artisan migrate'
alias samf='sail artisan migrate:fresh'
alias sams='sail artisan migrate:fresh --seed'
alias sat='sail artisan test'
alias laravel-setup='curl -L https://gist.github.com/zonehisa/ca286a062e71ed4e1446e2b996c4b2e6/raw -o setup_laravel_sail.sh && chmod +x setup_laravel_sail.sh && ./setup_laravel_sail.sh'

# ============================================
# 関数
# ============================================
# Laravel新規プロジェクト作成
function laravel-new() {
    if [ -z "$1" ]; then
        echo "Usage: laravel-new <project-name>"
        return 1
    fi

    docker run -it --rm --user "$(id -u):$(id -g)" \
        -v "$(pwd):/app" -w /app \
        -e COMPOSER_HOME=/tmp/composer \
        laravelsail/php84-composer:latest \
        bash -c "composer global require laravel/installer && /tmp/composer/vendor/bin/laravel new $1"

    cd "$1" || return

    docker run --rm -it -u=1000:1000 \
        -v "$(pwd)":/var/www -w /var/www \
        laravelsail/php84-composer \
        php artisan sail:install --with mariadb
}

# Composer（PHPバージョン自動検出）
function composer() {
    local php_ver=80

    if [ -f composer.lock ]; then
        local vers=( ${(f)"$(
            grep -E '"php".*8\.[0-9]' composer.lock \
            | grep -Eo '8\.[0-9]+' \
            | cut -d. -f1,2 \
            | sed 's/\.//g' \
            | sort -u
        )"} )

        for i in ${vers[@]}; do
            if [[ $i -gt $php_ver ]]; then
                php_ver=$i
            fi
        done
    else
        php_ver=84
    fi

    # Sailのcomposerイメージは php82/php83/php84まで
    if [[ $php_ver -ge 85 ]]; then
        php_ver=84
    fi

    docker run --rm -it \
        -u "$(id -u):$(id -g)" \
        -v "$PWD":/app -w /app \
        "laravelsail/php${php_ver}-composer:latest" \
        composer "$@"
}

# ディレクトリを作成して移動
function mkcd() {
    mkdir -p "$1" && cd "$1"
}

# ファイルを探して開く
function ff() {
    find . -type f -iname "*$1*"
}

# プロセスを探す
function psgrep() {
    ps aux | grep -v grep | grep -i -e VSZ -e "$1"
}

# ghqリポジトリをfzfで選択
function ghq-fzf() {
  local src=$(ghq list | fzf --preview "bat --color=always --style=header,grid --line-range :80 $(ghq root)/{}/README.*")
  if [ -n "$src" ]; then
    BUFFER="cd $(ghq root)/$src"
    zle accept-line
  fi
  zle -R -c
}

if is_interactive_shell && has_tty; then
    zle -N ghq-fzf
    bindkey '^g' ghq-fzf
fi

# ============================================
# ツール初期化
# ============================================
# fzf
if is_interactive_shell && has_tty && [ -f ~/.fzf.zsh ]; then
    source ~/.fzf.zsh
fi

# zoxide（cdの代替）
if command -v zoxide &> /dev/null; then
    eval "$(zoxide init zsh)"
    alias cd='z'
fi

# sheldon（プラグイン管理 → zeno等をロード）
if is_interactive_shell && command -v sheldon &> /dev/null; then
    eval "$(sheldon source)"
fi

# Zeno キーバインド（sheldon経由でロード後に設定）
if is_interactive_shell && has_tty && [[ -n $ZENO_LOADED ]]; then
  function _zeno_completion_with_nb_space() {
    if [[ "$LBUFFER" == "nb e" || "$LBUFFER" == "nb edit" ]]; then
      LBUFFER+=" "
    fi
    zle zeno-completion
  }
  zle -N _zeno_completion_with_nb_space

  bindkey '^I'   _zeno_completion_with_nb_space
  bindkey '^i'   _zeno_completion_with_nb_space
  bindkey -M emacs '^I' _zeno_completion_with_nb_space
  bindkey -M viins '^I' _zeno_completion_with_nb_space
  bindkey '^xx'  zeno-insert-snippet
  bindkey '^x '  zeno-insert-space
  bindkey '^x^m' accept-line
  bindkey '^x^z' zeno-toggle-auto-snippet
  bindkey '^xp'  zeno-preprompt
  bindkey '^xs'  zeno-preprompt-snippet
  bindkey ' '    zeno-auto-snippet
  bindkey '^]'   zeno-auto-snippet
  bindkey '^r'   zeno-smart-history-selection
fi

# Starship（プロンプト）
if is_interactive_shell && command -v starship &> /dev/null; then
    eval "$(starship init zsh)"
fi

# nb add article - Add a note with article title and URL
# Usage: nba <url>           - Auto-fetch title
#        nba <title> <url>   - Manual title
function nba() {
    if [ $# -lt 1 ]; then
        echo "Usage: nba <url>           # Auto-fetch title"
        echo "       nba <title> <url>   # Manual title"
        return 1
    fi

    local title=""
    local url=""

    if [ $# -eq 1 ]; then
        url="$1"
        echo "Fetching title from: $url"

        title=$(curl -sL --max-redirs 3 --max-time 5 --compressed "$url" | head -c 512 | perl -0777 -ne 'print $1 if /<title[^>]*>([^<]+)<\/title>/i')
        title=$(echo "$title" | perl -pe 's/^\s+|\s+$//g; s/\s+/ /g')
        if [ -z "$title" ]; then
            echo "Error: Could not fetch title from URL"
            return 1
        fi
        echo "Title: $title"
    else
        title="$1"
        url="$2"
    fi

    local content="# ${title}

参照: [${title}](${url})"
    nb add --filename "${title}.md" --content "$content"
    echo "Note created: [${title}](${url})"
}

# nb query - Search notes and select with fzf preview
# Usage: nbq <search query>
function nbq() {
    if [ -z "$1" ]; then
        echo "Usage: nbq <search query>"
        return 1
    fi

    local query="$*"
    local results=$(nb q "$query" --no-color 2>/dev/null | grep -E '^\[[0-9]+\]')

    if [ -z "$results" ]; then
        echo "No results found for: $query"
        return 1
    fi

    export _NBQ_QUERY="$query"
    local selected=$(echo "$results" | fzf --ansi         --preview 'note_id=$(echo {} | sed -E "s/^\[([0-9]+)\].*/\1/");
                   echo "=== Note [$note_id] ===";
                   echo "";
                   nb show "$note_id" | head -5;
                   echo "";
                   echo "=== Matching lines ===";
                   echo "";
                   nb show "$note_id" | grep -i --color=always -C 2 "$_NBQ_QUERY" | head -30'         --preview-window=right:60%:wrap         --header "Search: $query")
    unset _NBQ_QUERY

    if [ -n "$selected" ]; then
        local note_id=$(echo "$selected" | sed -E 's/^\[([0-9]+)\].*/\1/')
        nb edit "$note_id"
    fi
}

# nb paste image - Save clipboard image and import it into nb
# Usage: nbp [filename]
function nbp() {
    if ! command -v pngpaste >/dev/null 2>&1; then
        echo "Error: pngpaste is not installed"
        return 1
    fi

    local filename="${1:-clipboard-$(date +%Y%m%d%H%M%S).png}"
    local tmpfile="/tmp/${filename}"

    if ! pngpaste "$tmpfile" 2>/dev/null; then
        echo "Error: Clipboard does not contain an image"
        return 1
    fi

    if ! nb import "$tmpfile"; then
        rm -f "$tmpfile"
        echo "Error: nb import failed"
        return 1
    fi

    rm -f "$tmpfile"
    echo "Imported image: ${filename}"
}

# opencode
export PATH="$HOME/.opencode/bin:$PATH"
export T3CODE_TELEMETRY_ENABLED=false
