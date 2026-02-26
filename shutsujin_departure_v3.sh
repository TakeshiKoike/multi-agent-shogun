#!/usr/bin/env bash
# 看護教育カスタマイズ版 出陣スクリプト（3人体制）v3 — Windows(MSYS2/Git Bash)互換
# Nursing Education Customized Deployment Script
#
# v3変更点: python3/python自動検出, venvパス(bin/Scripts)自動検出, Windows symlink回避
#
# 構成: 先生(shogun) → リーダー看護師(leader_nurse) → 看護師1-2(nurse1, nurse2)
#
# 使用方法:
#   ./shutsujin_departure_v3.sh           # 全エージェント起動（前回の状態を維持）
#   ./shutsujin_departure_v3.sh -c        # キューをリセットして起動（クリーンスタート）
#   ./shutsujin_departure_v3.sh -s        # セットアップのみ（Claude起動なし）
#   ./shutsujin_departure_v3.sh -h        # ヘルプ表示

set -e

# スクリプトのディレクトリを取得
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# ═══════════════════════════════════════════════════════════════════════════════
# OS/環境検出
# ═══════════════════════════════════════════════════════════════════════════════
UNAME_S="$(uname -s)"
IS_WINDOWS=false
case "$UNAME_S" in
    MINGW*|MSYS*|CYGWIN*) IS_WINDOWS=true ;;
esac

# Python コマンド自動検出（python3 → python フォールバック）
PYTHON_CMD=""
if command -v python3 &>/dev/null; then
    PYTHON_CMD="python3"
elif command -v python &>/dev/null; then
    PYTHON_CMD="python"
fi

# venv内のPython/pipパス検出関数
venv_python() {
    local vdir="$1"
    if [ -f "$vdir/bin/python3" ]; then
        echo "$vdir/bin/python3"
    elif [ -f "$vdir/bin/python" ]; then
        echo "$vdir/bin/python"
    elif [ -f "$vdir/Scripts/python.exe" ]; then
        echo "$vdir/Scripts/python.exe"
    elif [ -f "$vdir/Scripts/python" ]; then
        echo "$vdir/Scripts/python"
    fi
}

venv_pip() {
    local vdir="$1"
    if [ -f "$vdir/bin/pip" ]; then
        echo "$vdir/bin/pip"
    elif [ -f "$vdir/Scripts/pip.exe" ]; then
        echo "$vdir/Scripts/pip.exe"
    elif [ -f "$vdir/Scripts/pip" ]; then
        echo "$vdir/Scripts/pip"
    fi
}

# 言語設定を読み取り（デフォルト: ja）
LANG_SETTING="ja"
if [ -f "./config/settings.yaml" ]; then
    LANG_SETTING=$(grep "^language:" ./config/settings.yaml 2>/dev/null | awk '{print $2}' || echo "ja")
fi

# シェル設定を読み取り（デフォルト: bash）
SHELL_SETTING="bash"
if [ -f "./config/settings.yaml" ]; then
    SHELL_SETTING=$(grep "^shell:" ./config/settings.yaml 2>/dev/null | awk '{print $2}' || echo "bash")
fi

# ═══════════════════════════════════════════════════════════════════════════════
# Python venv プリフライトチェック
# ═══════════════════════════════════════════════════════════════════════════════
VENV_DIR="$SCRIPT_DIR/.venv"
VENV_PY=$(venv_python "$VENV_DIR")

if [ -z "$VENV_PY" ] || ! "$VENV_PY" -c "import yaml" 2>/dev/null; then
    echo -e "\033[1;33m[INFO]\033[0m Python venv をセットアップ中..."
    if [ -n "$PYTHON_CMD" ]; then
        "$PYTHON_CMD" -m venv "$VENV_DIR" 2>/dev/null || {
            echo -e "\033[1;31m[ERROR]\033[0m $PYTHON_CMD -m venv に失敗しました。"
            exit 1
        }
        VENV_PIP=$(venv_pip "$VENV_DIR")
        if [ -z "$VENV_PIP" ]; then
            echo -e "\033[1;31m[ERROR]\033[0m venv内のpipが見つかりません。"
            exit 1
        fi
        "$VENV_PIP" install -r "$SCRIPT_DIR/requirements.txt" -q 2>/dev/null || {
            echo -e "\033[1;31m[ERROR]\033[0m pip install に失敗しました。"
            exit 1
        }
        VENV_PY=$(venv_python "$VENV_DIR")
        echo -e "\033[1;32m[OK]\033[0m Python venv セットアップ完了"
    else
        echo -e "\033[1;31m[ERROR]\033[0m python3/python が見つかりません。first_setup_v3.sh を実行してください。"
        exit 1
    fi
fi

# 看護師構成（固定: 2人）
_NURSE_COUNT=2
_NURSE_IDS_STR="nurse1 nurse2"

# 色付きログ関数
log_info() {
    echo -e "\033[1;33m[INFO]\033[0m $1"
}

log_success() {
    echo -e "\033[1;32m[OK]\033[0m $1"
}

log_action() {
    echo -e "\033[1;36m[>>]\033[0m $1"
}

# ═══════════════════════════════════════════════════════════════════════════════
# プロンプト生成関数（bash/zsh対応）
# ═══════════════════════════════════════════════════════════════════════════════
generate_prompt() {
    local label="$1"
    local color="$2"
    local shell_type="$3"

    if [ "$shell_type" == "zsh" ]; then
        echo "(%F{${color}}%B${label}%b%f) %F{green}%B%~%b%f%# "
    else
        local color_code
        case "$color" in
            red)     color_code="1;31" ;;
            green)   color_code="1;32" ;;
            yellow)  color_code="1;33" ;;
            blue)    color_code="1;34" ;;
            magenta) color_code="1;35" ;;
            cyan)    color_code="1;36" ;;
            *)       color_code="1;37" ;;
        esac
        echo "(\[\033[${color_code}m\]${label}\[\033[0m\]) \[\033[1;32m\]\w\[\033[0m\]\$ "
    fi
}

# ═══════════════════════════════════════════════════════════════════════════════
# オプション解析
# ═══════════════════════════════════════════════════════════════════════════════
SETUP_ONLY=false
CLEAN_MODE=false
SHELL_OVERRIDE=""

while [[ $# -gt 0 ]]; do
    case $1 in
        -s|--setup-only)
            SETUP_ONLY=true
            shift
            ;;
        -c|--clean)
            CLEAN_MODE=true
            shift
            ;;
        -shell|--shell)
            if [[ -n "$2" && "$2" != -* ]]; then
                SHELL_OVERRIDE="$2"
                shift 2
            else
                echo "エラー: -shell オプションには bash または zsh を指定してください"
                exit 1
            fi
            ;;
        -h|--help)
            echo ""
            echo "看護教育カスタマイズ版 出陣スクリプト v3（3人体制・Windows互換）"
            echo ""
            echo "使用方法: ./shutsujin_departure_v3.sh [オプション]"
            echo ""
            echo "オプション:"
            echo "  -c, --clean         キューとダッシュボードをリセットして起動（クリーンスタート）"
            echo "  -s, --setup-only    tmuxセッションのセットアップのみ（Claude起動なし）"
            echo "  -shell, --shell SH  シェルを指定（bash または zsh）"
            echo "  -h, --help          このヘルプを表示"
            echo ""
            echo "構成:"
            echo "  先生(shogun):        Opus（プロジェクト統括）"
            echo "  リーダー看護師:       Opus（タスク分解 + 管理 + 品質チェック）"
            echo "  看護師1-2:           Opus（実作業担当）"
            echo ""
            echo "例:"
            echo "  ./shutsujin_departure_v3.sh              # 前回の状態を維持して起動"
            echo "  ./shutsujin_departure_v3.sh -c           # クリーンスタート（キューリセット）"
            echo "  ./shutsujin_departure_v3.sh -s           # セットアップのみ（手動でClaude起動）"
            echo ""
            exit 0
            ;;
        *)
            echo "不明なオプション: $1"
            echo "./shutsujin_departure_v3.sh -h でヘルプを表示"
            exit 1
            ;;
    esac
done

# シェル設定のオーバーライド
if [ -n "$SHELL_OVERRIDE" ]; then
    if [[ "$SHELL_OVERRIDE" == "bash" || "$SHELL_OVERRIDE" == "zsh" ]]; then
        SHELL_SETTING="$SHELL_OVERRIDE"
    else
        echo "エラー: -shell オプションには bash または zsh を指定してください"
        exit 1
    fi
fi

# ═══════════════════════════════════════════════════════════════════════════════
# バナー表示
# ═══════════════════════════════════════════════════════════════════════════════
show_banner() {
    clear
    echo ""
    echo -e "\033[1;36m╔══════════════════════════════════════════════════════════════╗\033[0m"
    echo -e "\033[1;36m║\033[0m  \033[1;37m看護教育マルチエージェント 起動スクリプト v3\033[0m              \033[1;36m║\033[0m"
    echo -e "\033[1;36m║\033[0m  \033[1;33mNursing Education Multi-Agent System (Win compatible)\033[0m    \033[1;36m║\033[0m"
    echo -e "\033[1;36m╚══════════════════════════════════════════════════════════════╝\033[0m"
    echo ""
    echo -e "  \033[1;35m先生\033[0m(Shogun) → \033[1;31mリーダー看護師\033[0m → \033[1;34m看護師1\033[0m, \033[1;34m看護師2\033[0m"
    echo ""
    echo -e "  \033[1;33m┏━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┓\033[0m"
    echo -e "  \033[1;33m┃\033[0m  全員 \033[1;37mOpus\033[0m モデル  |  看護師さん風の口調                 \033[1;33m┃\033[0m"
    echo -e "  \033[1;33m┗━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┛\033[0m"
    echo ""
    if [ "$IS_WINDOWS" = true ]; then
        echo -e "  \033[1;33m[Windows mode]\033[0m MSYS2/Git Bash 互換モード"
        echo ""
    fi
}

show_banner

log_info "セットアップを開始します"
echo ""

# ═══════════════════════════════════════════════════════════════════════════════
# STEP 1: 既存セッションクリーンアップ
# ═══════════════════════════════════════════════════════════════════════════════
log_info "既存のセッションを確認中..."
tmux kill-session -t multiagent 2>/dev/null && log_info "  └─ multiagent セッションを終了しました" || log_info "  └─ multiagent セッションは存在しません"
tmux kill-session -t shogun 2>/dev/null && log_info "  └─ shogun セッションを終了しました" || log_info "  └─ shogun セッションは存在しません"

# ═══════════════════════════════════════════════════════════════════════════════
# STEP 1.5: 前回記録のバックアップ（--clean時のみ）
# ═══════════════════════════════════════════════════════════════════════════════
if [ "$CLEAN_MODE" = true ]; then
    BACKUP_DIR="./logs/backup_$(date '+%Y%m%d_%H%M%S')"
    NEED_BACKUP=false

    if [ -f "./dashboard.md" ]; then
        if grep -q "cmd_" "./dashboard.md" 2>/dev/null; then
            NEED_BACKUP=true
        fi
    fi

    if [ -f "./queue/shogun_to_leader_nurse.yaml" ]; then
        if grep -q "id: cmd_" "./queue/shogun_to_leader_nurse.yaml" 2>/dev/null; then
            NEED_BACKUP=true
        fi
    fi

    if [ "$NEED_BACKUP" = true ]; then
        mkdir -p "$BACKUP_DIR" || true
        cp "./dashboard.md" "$BACKUP_DIR/" 2>/dev/null || true
        cp -r "./queue/reports" "$BACKUP_DIR/" 2>/dev/null || true
        cp -r "./queue/tasks" "$BACKUP_DIR/" 2>/dev/null || true
        cp "./queue/shogun_to_leader_nurse.yaml" "$BACKUP_DIR/" 2>/dev/null || true
        log_info "前回の記録をバックアップしました: $BACKUP_DIR"
    fi
fi

# ═══════════════════════════════════════════════════════════════════════════════
# STEP 2: キューディレクトリ確保 + リセット
# ═══════════════════════════════════════════════════════════════════════════════

[ -d ./queue/reports ] || mkdir -p ./queue/reports
[ -d ./queue/tasks ] || mkdir -p ./queue/tasks

# inbox ディレクトリ: Windowsでは通常ディレクトリ、Linux/macOSではシンボリックリンク
if [ "$IS_WINDOWS" = true ]; then
    # Windows: シンボリックリンクは管理者権限が必要なため、直接ディレクトリを使用
    [ -d ./queue/inbox ] || mkdir -p ./queue/inbox
    log_info "  └─ inbox: 直接ディレクトリ使用（Windows）"
elif [ "$UNAME_S" = "Darwin" ]; then
    [ -d ./queue/inbox ] || mkdir -p ./queue/inbox
else
    # Linux: inotifywait対策でLinux FSにシンボリックリンク
    INBOX_LINUX_DIR="$HOME/.local/share/multi-agent-shogun/inbox"
    if [ ! -L ./queue/inbox ]; then
        mkdir -p "$INBOX_LINUX_DIR"
        [ -d ./queue/inbox ] && cp ./queue/inbox/*.yaml "$INBOX_LINUX_DIR/" 2>/dev/null && rm -rf ./queue/inbox
        ln -sf "$INBOX_LINUX_DIR" ./queue/inbox
        log_info "  └─ inbox → Linux FS ($INBOX_LINUX_DIR) にシンボリックリンク作成"
    fi
fi

if [ "$CLEAN_MODE" = true ]; then
    log_info "キューファイルをリセット中..."

    # リーダー看護師用コマンドキュー
    echo "commands:" > ./queue/shogun_to_leader_nurse.yaml

    # 看護師タスクファイルリセット
    for i in $(seq 1 "$_NURSE_COUNT"); do
        cat > ./queue/tasks/nurse${i}.yaml << EOF
# 看護師${i}専用タスクファイル
task:
  task_id: null
  parent_cmd: null
  description: null
  target_path: null
  status: idle
  timestamp: ""
EOF
    done

    # リーダー看護師タスクファイル
    cat > ./queue/tasks/leader_nurse.yaml << EOF
# リーダー看護師専用タスクファイル
task:
  task_id: null
  parent_cmd: null
  description: null
  target_path: null
  status: idle
  timestamp: ""
EOF

    # 看護師レポートファイルリセット
    for i in $(seq 1 "$_NURSE_COUNT"); do
        cat > ./queue/reports/nurse${i}_report.yaml << EOF
worker_id: nurse${i}
task_id: null
timestamp: ""
status: idle
result: null
EOF
    done

    # agent inbox リセット
    for agent in shogun leader_nurse $_NURSE_IDS_STR; do
        echo "messages:" > "./queue/inbox/${agent}.yaml"
    done

    log_success "キューファイルのリセットが完了しました"
else
    log_info "前回のキュー・報告ファイルを維持します"
fi

# ═══════════════════════════════════════════════════════════════════════════════
# STEP 3: ダッシュボード初期化（--clean時のみ）
# ═══════════════════════════════════════════════════════════════════════════════
if [ "$CLEAN_MODE" = true ]; then
    log_info "ダッシュボードを初期化中..."
    TIMESTAMP=$(date "+%Y-%m-%d %H:%M")

    cat > ./dashboard.md << EOF
# 看護教育プロジェクト ダッシュボード
最終更新: ${TIMESTAMP}

## 要対応 - 先生のご判断をお待ちしています
なし

## 進行中
なし

## 完了
| 時刻 | プロジェクト | タスク | 結果 |
|------|------------|--------|------|

## 待機中
なし

## 伺い事項
なし
EOF

    log_success "ダッシュボードの初期化が完了しました"
else
    log_info "前回のダッシュボードを維持します"
fi
echo ""

# ═══════════════════════════════════════════════════════════════════════════════
# STEP 4: tmux の存在確認
# ═══════════════════════════════════════════════════════════════════════════════
if ! command -v tmux &> /dev/null; then
    echo ""
    echo "  [ERROR] tmux が見つかりません"
    if [ "$IS_WINDOWS" = true ]; then
        echo "  MSYS2ターミナルから実行するか、PATHに /c/msys64/usr/bin を追加してください"
        echo "  例: export PATH=\"/c/msys64/usr/bin:\$PATH\""
    else
        echo "  first_setup_v3.sh を先に実行してください"
    fi
    echo ""
    exit 1
fi

# ═══════════════════════════════════════════════════════════════════════════════
# STEP 5: shogun セッション作成（1ペイン）
# ═══════════════════════════════════════════════════════════════════════════════
log_action "先生(Shogun)のセッションを構築中..."

if ! tmux has-session -t shogun 2>/dev/null; then
    tmux new-session -d -s shogun -n main
fi

tmux set-option -g window-size latest
tmux set-option -g aggressive-resize on

SHOGUN_PROMPT=$(generate_prompt "先生" "magenta" "$SHELL_SETTING")
tmux send-keys -t shogun:main "cd \"$(pwd)\" && export PS1='${SHOGUN_PROMPT}' && clear" Enter
tmux set-option -p -t shogun:main @agent_id "shogun"

log_success "  └─ 先生(Shogun)セッション 構築完了"
echo ""

# pane-base-index を取得
PANE_BASE=$(tmux show-options -gv pane-base-index 2>/dev/null || echo 0)

# ═══════════════════════════════════════════════════════════════════════════════
# STEP 5.1: multiagent セッション作成（3ペイン: leader_nurse + nurse1 + nurse2）
# ═══════════════════════════════════════════════════════════════════════════════
log_action "リーダー看護師・看護師のセッションを構築中（3名配備）..."

if ! tmux new-session -d -s multiagent -n "agents" 2>/dev/null; then
    echo "  [ERROR] tmux セッション 'multiagent' の作成に失敗しました"
    echo "  tmux ls で確認し、tmux kill-session -t multiagent で削除してください"
    exit 1
fi

# 3ペイン作成（横に3分割）
tmux split-window -h -t "multiagent:agents"
tmux split-window -h -t "multiagent:agents"

# 均等にレイアウト
tmux select-layout -t "multiagent:agents" even-horizontal

# ペインラベル・エージェントID・色設定
PANE_LABELS=("leader_nurse" "nurse1" "nurse2")
AGENT_IDS=("leader_nurse" "nurse1" "nurse2")
PANE_COLORS=("red" "blue" "cyan")
MODEL_NAMES=("Opus" "Opus" "Opus")

for i in "${!AGENT_IDS[@]}"; do
    p=$((PANE_BASE + i))
    tmux select-pane -t "multiagent:agents.${p}" -T "${MODEL_NAMES[$i]}"
    tmux set-option -p -t "multiagent:agents.${p}" @agent_id "${AGENT_IDS[$i]}"
    tmux set-option -p -t "multiagent:agents.${p}" @model_name "${MODEL_NAMES[$i]}"
    tmux set-option -p -t "multiagent:agents.${p}" @current_task ""
    PROMPT_STR=$(generate_prompt "${PANE_LABELS[$i]}" "${PANE_COLORS[$i]}" "$SHELL_SETTING")
    tmux send-keys -t "multiagent:agents.${p}" "cd \"$(pwd)\" && export PS1='${PROMPT_STR}' && clear" Enter
done

# pane-border-format でモデル名を常時表示
tmux set-option -t multiagent -w pane-border-status top
tmux set-option -t multiagent -w pane-border-format '#{?pane_active,#[reverse],}#[bold]#{@agent_id}#[default] (#{@model_name}) #{@current_task}'

log_success "  └─ リーダー看護師・看護師 構築完了（3ペイン）"
echo ""

# ═══════════════════════════════════════════════════════════════════════════════
# STEP 6: Claude Code 起動（-s / --setup-only のときはスキップ）
# ═══════════════════════════════════════════════════════════════════════════════
if [ "$SETUP_ONLY" = false ]; then
    if ! command -v claude &> /dev/null; then
        log_info "claude コマンドが見つかりません"
        echo "  first_setup_v3.sh を再実行してください"
        exit 1
    fi

    log_action "全エージェントに Claude Code を起動中..."

    # 先生(Shogun): Opus
    tmux set-option -p -t "shogun:main" @agent_cli "claude"
    tmux send-keys -t shogun:main "claude --model opus --dangerously-skip-permissions"
    tmux send-keys -t shogun:main Enter
    log_info "  └─ 先生（Opus）起動"

    sleep 1

    # リーダー看護師（pane 0）: Opus
    p=$((PANE_BASE + 0))
    tmux set-option -p -t "multiagent:agents.${p}" @agent_cli "claude"
    tmux send-keys -t "multiagent:agents.${p}" "claude --model opus --dangerously-skip-permissions"
    tmux send-keys -t "multiagent:agents.${p}" Enter
    log_info "  └─ リーダー看護師（Opus）起動"

    # 看護師1-2: Opus
    for i in $(seq 1 "$_NURSE_COUNT"); do
        p=$((PANE_BASE + i))
        tmux set-option -p -t "multiagent:agents.${p}" @agent_cli "claude"
        tmux send-keys -t "multiagent:agents.${p}" "claude --model opus --dangerously-skip-permissions"
        tmux send-keys -t "multiagent:agents.${p}" Enter
    done
    log_info "  └─ 看護師1-2（Opus）起動"

    log_success "全エージェント起動完了（全員Opus）"
    echo ""

    # Claude Code の起動を待機
    echo "  Claude Code の起動を待機中（最大30秒）..."
    for i in {1..30}; do
        if tmux capture-pane -t shogun:main -p | grep -q "bypass permissions"; then
            echo "  └─ 先生の Claude Code 起動確認完了（${i}秒）"
            break
        fi
        sleep 1
    done

    # ═══════════════════════════════════════════════════════════════════
    # STEP 6.6: inbox_watcher起動（全エージェント）
    # ═══════════════════════════════════════════════════════════════════
    log_info "メールボックス監視を起動中..."

    mkdir -p "$SCRIPT_DIR/logs"
    for agent in shogun leader_nurse $_NURSE_IDS_STR; do
        [ -f "$SCRIPT_DIR/queue/inbox/${agent}.yaml" ] || echo "messages:" > "$SCRIPT_DIR/queue/inbox/${agent}.yaml"
    done

    # 既存のwatcherをkill
    pkill -f "inbox_watcher.sh" 2>/dev/null || true
    pkill -f "inotifywait.*queue/inbox" 2>/dev/null || true
    pkill -f "fswatch.*queue/inbox" 2>/dev/null || true
    sleep 1

    # 先生のwatcher
    nohup env ASW_DISABLE_ESCALATION=1 ASW_PROCESS_TIMEOUT=0 ASW_DISABLE_NORMAL_NUDGE=0 \
        bash "$SCRIPT_DIR/scripts/inbox_watcher.sh" shogun "shogun:main" "claude" \
        >> "$SCRIPT_DIR/logs/inbox_watcher_shogun.log" 2>&1 &
    disown

    # リーダー看護師のwatcher
    p=$((PANE_BASE + 0))
    nohup bash "$SCRIPT_DIR/scripts/inbox_watcher.sh" leader_nurse "multiagent:agents.${p}" "claude" \
        >> "$SCRIPT_DIR/logs/inbox_watcher_leader_nurse.log" 2>&1 &
    disown

    # 看護師のwatcher
    for i in $(seq 1 "$_NURSE_COUNT"); do
        p=$((PANE_BASE + i))
        nohup bash "$SCRIPT_DIR/scripts/inbox_watcher.sh" "nurse${i}" "multiagent:agents.${p}" "claude" \
            >> "$SCRIPT_DIR/logs/inbox_watcher_nurse${i}.log" 2>&1 &
        disown
    done

    log_success "  └─ 4エージェント分のinbox_watcher起動完了（先生+リーダー看護師+看護師2名）"

    log_info "指示書読み込みは各エージェントが自律実行（CLAUDE.md Session Start）"
    echo ""
fi

# ═══════════════════════════════════════════════════════════════════════════════
# 完了メッセージ
# ═══════════════════════════════════════════════════════════════════════════════
echo ""
echo -e "\033[1;32m╔══════════════════════════════════════════════════════════════╗\033[0m"
if [ "$SETUP_ONLY" = true ]; then
    echo -e "\033[1;32m║\033[0m  セットアップ完了！                                        \033[1;32m║\033[0m"
    echo -e "\033[1;32m║\033[0m  各ペインで手動で claude を起動してください                 \033[1;32m║\033[0m"
else
    echo -e "\033[1;32m║\033[0m  全エージェント起動完了！                                   \033[1;32m║\033[0m"
fi
echo -e "\033[1;32m╚══════════════════════════════════════════════════════════════╝\033[0m"
echo ""
echo "  セッション確認:"
echo "    tmux list-sessions"
echo ""
echo "  接続:"
echo "    tmux attach-session -t shogun        # 先生ウィンドウ"
echo "    tmux attach-session -t multiagent    # 看護師チームウィンドウ"
echo ""
