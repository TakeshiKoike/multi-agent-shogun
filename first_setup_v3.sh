#!/usr/bin/env bash
# ============================================================
# first_setup_v3.sh - 看護教育カスタマイズ版 初回セットアップ
# 3人体制（リーダー看護師 + 看護師1-2）用
# v3: Windows(MSYS2/Git Bash)互換
# ============================================================

set -e

# 色定義
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'
BOLD='\033[1m'

log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_step() { echo -e "\n${CYAN}${BOLD}━━━ $1 ━━━${NC}\n"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

RESULTS=()
HAS_ERROR=false

# OS/環境検出
UNAME_S="$(uname -s)"
IS_WINDOWS=false
case "$UNAME_S" in
    MINGW*|MSYS*|CYGWIN*) IS_WINDOWS=true ;;
esac

echo ""
echo "  ╔══════════════════════════════════════════════════════════════╗"
echo "  ║  看護教育マルチエージェント インストーラー v3                  ║"
echo "  ║  Nursing Education Multi-Agent Setup (Win compatible)       ║"
echo "  ╚══════════════════════════════════════════════════════════════╝"
echo ""
echo "  構成: 先生 → リーダー看護師 → 看護師1, 看護師2"
echo "  インストール先: $SCRIPT_DIR"
echo ""

# ============================================================
# STEP 1: OS チェック
# ============================================================
log_step "STEP 1: システム環境チェック"

if [ "$IS_WINDOWS" = true ]; then
    OS_NAME="Windows (${UNAME_S})"
    log_info "OS: $OS_NAME"
    log_info "環境: MSYS2/Git Bash"
elif [ "$UNAME_S" = "Darwin" ]; then
    OS_NAME="macOS"
    OS_VERSION="$(sw_vers -productVersion 2>/dev/null || echo 'unknown')"
    log_info "OS: $OS_NAME $OS_VERSION"
    log_info "環境: macOS"
elif [ -f /etc/os-release ]; then
    . /etc/os-release
    OS_NAME=$NAME
    OS_VERSION=$VERSION_ID
    log_info "OS: $OS_NAME $OS_VERSION"
    IS_WSL=false
    if grep -qi microsoft /proc/version 2>/dev/null; then
        log_info "環境: WSL (Windows Subsystem for Linux)"
        IS_WSL=true
    else
        log_info "環境: Native Linux"
    fi
else
    OS_NAME="Unknown"
    log_warn "OS情報を取得できませんでした"
fi

RESULTS+=("システム環境: OK")

# ============================================================
# STEP 2: tmux チェック
# ============================================================
log_step "STEP 2: tmux チェック"

if command -v tmux &> /dev/null; then
    TMUX_VERSION=$(tmux -V | awk '{print $2}')
    log_success "tmux がインストール済みです (v$TMUX_VERSION)"
    RESULTS+=("tmux: OK (v$TMUX_VERSION)")
else
    log_warn "tmux がインストールされていません"
    if [ "$IS_WINDOWS" = true ]; then
        log_info "MSYS2ターミナルで以下を実行してください:"
        log_info "  pacman -S tmux"
        log_info "またはPATHに /c/msys64/usr/bin を追加してください"
        RESULTS+=("tmux: 未インストール（MSYS2 pacman -S tmux で導入）")
        HAS_ERROR=true
    elif command -v apt-get &> /dev/null; then
        log_info "tmux をインストール中..."
        sudo apt-get update -qq 2>/dev/null && sudo apt-get install -y tmux 2>/dev/null
        if command -v tmux &> /dev/null; then
            TMUX_VERSION=$(tmux -V | awk '{print $2}')
            log_success "tmux インストール完了 (v$TMUX_VERSION)"
            RESULTS+=("tmux: インストール完了 (v$TMUX_VERSION)")
        else
            log_error "tmux のインストールに失敗しました"
            RESULTS+=("tmux: インストール失敗")
            HAS_ERROR=true
        fi
    else
        log_error "手動で tmux をインストールしてください"
        RESULTS+=("tmux: 未インストール")
        HAS_ERROR=true
    fi
fi

# ============================================================
# STEP 3: Python3 / venv チェック
# ============================================================
log_step "STEP 3: Python3 / venv チェック"

# Python コマンド自動検出
PYTHON_CMD=""
if command -v python3 &>/dev/null; then
    PYTHON_CMD="python3"
elif command -v python &>/dev/null; then
    PYTHON_CMD="python"
fi

# venvパス検出関数
venv_python() {
    local vdir="$1"
    if [ -f "$vdir/bin/python3" ]; then echo "$vdir/bin/python3"
    elif [ -f "$vdir/bin/python" ]; then echo "$vdir/bin/python"
    elif [ -f "$vdir/Scripts/python.exe" ]; then echo "$vdir/Scripts/python.exe"
    elif [ -f "$vdir/Scripts/python" ]; then echo "$vdir/Scripts/python"
    fi
}

venv_pip() {
    local vdir="$1"
    if [ -f "$vdir/bin/pip" ]; then echo "$vdir/bin/pip"
    elif [ -f "$vdir/Scripts/pip.exe" ]; then echo "$vdir/Scripts/pip.exe"
    elif [ -f "$vdir/Scripts/pip" ]; then echo "$vdir/Scripts/pip"
    fi
}

VENV_DIR="$SCRIPT_DIR/.venv"
VENV_PY=$(venv_python "$VENV_DIR")

if [ -n "$VENV_PY" ] && "$VENV_PY" -c "import yaml" 2>/dev/null; then
    log_success "Python venv + PyYAML がセットアップ済みです"
    RESULTS+=("venv + PyYAML: OK")
else
    log_info "Python venv をセットアップ中..."
    if [ -n "$PYTHON_CMD" ]; then
        log_info "Python: $PYTHON_CMD ($($PYTHON_CMD --version 2>&1))"
        if "$PYTHON_CMD" -m venv "$VENV_DIR" 2>/dev/null; then
            log_success "venv 作成完了"
            VENV_PIP=$(venv_pip "$VENV_DIR")
            if [ -n "$VENV_PIP" ] && [ -f "$SCRIPT_DIR/requirements.txt" ]; then
                if "$VENV_PIP" install -r "$SCRIPT_DIR/requirements.txt" 2>/dev/null; then
                    log_success "PyYAML インストール完了"
                    RESULTS+=("venv + PyYAML: セットアップ完了")
                else
                    log_error "pip install に失敗しました"
                    RESULTS+=("venv + PyYAML: pip失敗")
                    HAS_ERROR=true
                fi
            elif [ -z "$VENV_PIP" ]; then
                log_error "venv内のpipが見つかりません"
                RESULTS+=("venv: pip未検出")
                HAS_ERROR=true
            fi
        else
            log_error "$PYTHON_CMD -m venv に失敗しました"
            RESULTS+=("venv: 作成失敗")
            HAS_ERROR=true
        fi
    else
        log_error "python3/python が必要です"
        if [ "$IS_WINDOWS" = true ]; then
            log_info "PATHにPythonのインストールディレクトリを追加してください"
            log_info "例: export PATH=\"/c/Users/\$USER/AppData/Local/Programs/Python/Python313:\$PATH\""
        fi
        RESULTS+=("python: 未インストール")
        HAS_ERROR=true
    fi
fi

# ============================================================
# STEP 4: Claude Code CLI チェック
# ============================================================
log_step "STEP 4: Claude Code CLI チェック"

export PATH="$HOME/.local/bin:$PATH"

if command -v claude &> /dev/null; then
    CLAUDE_VERSION=$(claude --version 2>&1)
    log_success "Claude Code CLI がインストール済みです"
    log_info "バージョン: $CLAUDE_VERSION"
    RESULTS+=("Claude Code CLI: OK")
else
    log_warn "Claude Code CLI が見つかりません"
    if [ "$IS_WINDOWS" = true ]; then
        log_info "npm install -g @anthropic-ai/claude-code でインストールしてください"
        RESULTS+=("Claude Code CLI: 未インストール")
        HAS_ERROR=true
    else
        log_info "インストール中..."
        curl -fsSL https://claude.ai/install.sh | bash
        export PATH="$HOME/.local/bin:$PATH"
        if command -v claude &> /dev/null; then
            log_success "Claude Code CLI インストール完了"
            RESULTS+=("Claude Code CLI: インストール完了")
        else
            log_error "インストールに失敗しました"
            RESULTS+=("Claude Code CLI: インストール失敗")
            HAS_ERROR=true
        fi
    fi
fi

# ============================================================
# STEP 5: ディレクトリ構造作成
# ============================================================
log_step "STEP 5: ディレクトリ構造作成"

DIRECTORIES=(
    "queue/tasks"
    "queue/reports"
    "queue/inbox"
    "config"
    "instructions"
    "instructions/roles"
    "logs"
    "context"
)

CREATED_COUNT=0
for dir in "${DIRECTORIES[@]}"; do
    if [ ! -d "$SCRIPT_DIR/$dir" ]; then
        mkdir -p "$SCRIPT_DIR/$dir"
        log_info "作成: $dir/"
        CREATED_COUNT=$((CREATED_COUNT + 1))
    fi
done

log_success "ディレクトリ構造 OK (新規作成: $CREATED_COUNT)"
RESULTS+=("ディレクトリ構造: OK")

# ============================================================
# STEP 6: 設定ファイル初期化
# ============================================================
log_step "STEP 6: 設定ファイル初期化"

if [ ! -f "$SCRIPT_DIR/config/settings.yaml" ]; then
    cat > "$SCRIPT_DIR/config/settings.yaml" << EOF
# 看護教育マルチエージェント 設定ファイル

# 言語設定
language: ja

# シェル設定
shell: bash

# ログ設定
logging:
  level: info
  path: "$SCRIPT_DIR/logs/"
EOF
    log_success "settings.yaml を作成しました"
else
    log_info "config/settings.yaml は既に存在します"
fi

RESULTS+=("設定ファイル: OK")

# ============================================================
# STEP 7: キューファイル初期化（看護師3人体制用）
# ============================================================
log_step "STEP 7: キューファイル初期化（3人体制）"

# リーダー看護師用タスクファイル
LEADER_TASK="$SCRIPT_DIR/queue/tasks/leader_nurse.yaml"
if [ ! -f "$LEADER_TASK" ]; then
    cat > "$LEADER_TASK" << EOF
# リーダー看護師専用タスクファイル
task:
  task_id: null
  parent_cmd: null
  description: null
  target_path: null
  status: idle
  timestamp: ""
EOF
fi
log_info "リーダー看護師タスクファイルを確認/作成しました"

# 看護師用タスクファイル作成
for i in 1 2; do
    TASK_FILE="$SCRIPT_DIR/queue/tasks/nurse${i}.yaml"
    if [ ! -f "$TASK_FILE" ]; then
        cat > "$TASK_FILE" << EOF
# 看護師${i}専用タスクファイル
task:
  task_id: null
  parent_cmd: null
  description: null
  target_path: null
  status: idle
  timestamp: ""
EOF
    fi
done
log_info "看護師タスクファイル (1-2) を確認/作成しました"

# 看護師用レポートファイル作成
for i in 1 2; do
    REPORT_FILE="$SCRIPT_DIR/queue/reports/nurse${i}_report.yaml"
    if [ ! -f "$REPORT_FILE" ]; then
        cat > "$REPORT_FILE" << EOF
worker_id: nurse${i}
task_id: null
timestamp: ""
status: idle
result: null
EOF
    fi
done
log_info "看護師レポートファイル (1-2) を確認/作成しました"

# inbox ファイル作成
for agent in shogun leader_nurse nurse1 nurse2; do
    INBOX_FILE="$SCRIPT_DIR/queue/inbox/${agent}.yaml"
    if [ ! -f "$INBOX_FILE" ]; then
        echo "messages:" > "$INBOX_FILE"
    fi
done
log_info "inbox ファイルを確認/作成しました"

# コマンドキューファイル
if [ ! -f "$SCRIPT_DIR/queue/shogun_to_leader_nurse.yaml" ]; then
    echo "commands:" > "$SCRIPT_DIR/queue/shogun_to_leader_nurse.yaml"
fi
log_info "コマンドキューファイルを確認/作成しました"

RESULTS+=("キューファイル: OK")

# ============================================================
# STEP 8: 実行権限設定
# ============================================================
log_step "STEP 8: 実行権限設定"

SCRIPTS=(
    "shutsujin_departure_v3.sh"
    "first_setup_v3.sh"
    "shutsujin_departure_v2.sh"
    "first_setup_v2.sh"
)

for script in "${SCRIPTS[@]}"; do
    if [ -f "$SCRIPT_DIR/$script" ]; then
        chmod +x "$SCRIPT_DIR/$script"
        log_info "$script に実行権限を付与しました"
    fi
done

RESULTS+=("実行権限: OK")

# ============================================================
# 結果サマリー
# ============================================================
echo ""
echo "  ╔══════════════════════════════════════════════════════════════╗"
echo "  ║  セットアップ結果サマリー                                     ║"
echo "  ╚══════════════════════════════════════════════════════════════╝"
echo ""

for result in "${RESULTS[@]}"; do
    if [[ $result == *"未インストール"* ]] || [[ $result == *"失敗"* ]]; then
        echo -e "  ${RED}x${NC} $result"
    else
        echo -e "  ${GREEN}o${NC} $result"
    fi
done

echo ""

if [ "$HAS_ERROR" = true ]; then
    echo "  一部の依存関係が不足しています。上記を確認してください。"
else
    echo "  セットアップ完了！"
fi

echo ""
echo "  次のステップ:"
echo "    ./shutsujin_departure_v3.sh        # 全エージェント起動"
echo "    ./shutsujin_departure_v3.sh -s     # セットアップのみ（手動起動）"
echo "    ./shutsujin_departure_v3.sh -c     # クリーンスタート"
echo ""

if [ "$HAS_ERROR" = true ]; then
    exit 1
fi
