#!/usr/bin/env bash

################################################################################
# Automated Deployment Script for Dockerized Applications
# Cleaner, safer, and more maintainable version
################################################################################

set -euo pipefail
IFS=$'\n\t'

# Colors
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m'

# Environment / defaults
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="${SCRIPT_DIR}/deploy_$(date +%Y%m%d_%H%M%S)_$$.log"
TMP_WORKDIR=""
CLEANUP_MODE=false
NONINTERACTIVE=false

# Inputs (can be set via env or will be prompted)
GIT_REPO_URL="${GIT_REPO_URL:-}"
PAT="${PAT:-}"
BRANCH_NAME="${BRANCH_NAME:-main}"
SSH_USERNAME="${SSH_USERNAME:-}"
SERVER_IP="${SERVER_IP:-}"
SSH_KEY_PATH="${SSH_KEY_PATH:-}"
APP_PORT="${APP_PORT:-}"
PROJECT_NAME="${PROJECT_NAME:-}"
REMOTE_DEPLOY_DIR="${REMOTE_DEPLOY_DIR:-}"

# SSH options
SSH_OPTS_COMMON="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10"

################################################################################
# Logging
################################################################################
log() {
    local level="$1"; shift
    local timestamp
    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"
    echo -e "${timestamp} ${level} $*" | tee -a "$LOG_FILE"
}
log_info()    { log "${BLUE}[INFO]${NC}" "$@"; }
log_success() { log "${GREEN}[SUCCESS]${NC}" "$@"; }
log_warn()    { log "${YELLOW}[WARN]${NC}" "$@"; }
log_error()   { log "${RED}[ERROR]${NC}" "$@"; }

error_exit() {
    log_error "$1"
    exit "${2:-1}"
}

################################################################################
# Utility checks
################################################################################
require_cmd() {
    local cmd="$1"
    if ! command -v "$cmd" >/dev/null 2>&1; then
        error_exit "Required command not found: $cmd"
    fi
}

validate_url() {
    [[ "$1" =~ ^https?:// ]] || return 1
}

validate_ip() {
    [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
}

validate_port() {
    [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ] || return 1
}

validate_file_exists() {
    [ -f "$1" ] || return 1
}

################################################################################
# Cleanup / traps
################################################################################
on_exit() {
    local rc=$?
    if [ -n "$TMP_WORKDIR" ] && [ -d "$TMP_WORKDIR" ]; then
        rm -rf "$TMP_WORKDIR" || true
    fi
    if [ $rc -ne 0 ]; then
        log_error "Script exited with code $rc. See log: $LOG_FILE"
    fi
    exit $rc
}
trap on_exit EXIT

################################################################################
# Argument parsing (supports --cleanup and --non-interactive)
################################################################################
for arg in "$@"; do
    case "$arg" in
        --cleanup) CLEANUP_MODE=true; shift ;;
        --non-interactive) NONINTERACTIVE=true; shift ;;
        --help|-h) echo "Usage: $0 [--cleanup] [--non-interactive]"; exit 0 ;;
        *) ;;
    esac
done

################################################################################
# Interactive prompts (use env values if set)
################################################################################
prompt_if_empty() {
    local varname="$1"; local prompt="$2"; local hide="${3:-false}"
    local val="${!varname:-}"
    if [ -n "$val" ] || [ "$NONINTERACTIVE" = true ]; then
        # keep existing or empty in non-interactive
        export "$varname"="$val"
        return
    fi
    if [ "$hide" = true ]; then
        read -rsp "$prompt: " val
        echo
    else
        read -rp "$prompt: " val
    fi
    export "$varname"="$val"
}

collect_parameters() {
    log_info "Collecting parameters (interactive:${NONINTERACTIVE})"

    prompt_if_empty GIT_REPO_URL "Git repository URL (https://...)"
    validate_url "$GIT_REPO_URL" || error_exit "Invalid repository URL"

    if [ -z "$PAT" ] && [ "$NONINTERACTIVE" = false ]; then
        prompt_if_empty PAT "Personal Access Token (PAT)" true
    fi

    read -rp "Branch name [${BRANCH_NAME}]: " tmp_branch || true
    BRANCH_NAME="${tmp_branch:-$BRANCH_NAME}"

    prompt_if_empty SSH_USERNAME "Remote SSH username"
    [ -n "$SSH_USERNAME" ] || error_exit "SSH username required"

    prompt_if_empty SERVER_IP "Remote server IP"
    validate_ip "$SERVER_IP" || error_exit "Invalid server IP"

    prompt_if_empty SSH_KEY_PATH "SSH key path (e.g. ~/.ssh/id_rsa)"
    SSH_KEY_PATH="${SSH_KEY_PATH/#\~/$HOME}"
    validate_file_exists "$SSH_KEY_PATH" || error_exit "SSH key not found: $SSH_KEY_PATH"
    chmod 600 "$SSH_KEY_PATH" || true

    prompt_if_empty APP_PORT "Application internal port (container)" 
    validate_port "$APP_PORT" || error_exit "Invalid application port"

    PROJECT_NAME="${PROJECT_NAME:-$(basename "${GIT_REPO_URL}" .git)}"
    REMOTE_DEPLOY_DIR="${REMOTE_DEPLOY_DIR:-/home/${SSH_USERNAME}/${PROJECT_NAME}}"

    log_info "Repo: ${GIT_REPO_URL}"
    log_info "Branch: ${BRANCH_NAME}"
    log_info "Server: ${SSH_USERNAME}@${SERVER_IP}"
    log_info "Project: ${PROJECT_NAME}"
    log_info "Remote dir: ${REMOTE_DEPLOY_DIR}"
    log_info "App port: ${APP_PORT}"
}

################################################################################
# Git operations (clone or update)
################################################################################
clone_repository() {
    log_info "Cloning repository..."

    TMP_WORKDIR="$(mktemp -d /tmp/deploy.XXXXXX)"
    local repo_dir="${TMP_WORKDIR}/${PROJECT_NAME}"
    local auth_url="${GIT_REPO_URL}"

    # If PAT provided and repo is https, construct auth URL but don't log PAT
    if [ -n "$PAT" ] && [[ "$GIT_REPO_URL" =~ ^https:// ]]; then
        auth_url="${GIT_REPO_URL/https:\/\//https:\/\/${PAT}@}"
    fi

    if git ls-remote --heads "$GIT_REPO_URL" "$BRANCH_NAME" >/dev/null 2>&1; then
        git clone -b "$BRANCH_NAME" --depth 1 "$auth_url" "$repo_dir" >> "$LOG_FILE" 2>&1 || error_exit "Failed to clone repository"
    else
        error_exit "Branch ${BRANCH_NAME} not found in repo"
    fi

    cd "$repo_dir" || error_exit "Failed to cd into repo dir"
    log_success "Repository cloned to $repo_dir"
}

################################################################################
# Verify project
################################################################################
verify_project_structure() {
    log_info "Verifying project structure"
    if [ ! -f "Dockerfile" ] && [ ! -f "docker-compose.yml" ] && [ ! -f "docker-compose.yaml" ]; then
        error_exit "No Dockerfile or docker-compose.yml found"
    fi
    [ -f "Dockerfile" ] && log_info "Dockerfile detected"
    [ -f "docker-compose.yml" ] || [ -f "docker-compose.yaml" ] && log_info "docker-compose detected"
}

################################################################################
# Test SSH
################################################################################
test_ssh_connection() {
    log_info "Testing SSH connection"
    local ssh_opts="-i ${SSH_KEY_PATH} ${SSH_OPTS_COMMON}"
    if ssh $ssh_opts "${SSH_USERNAME}@${SERVER_IP}" "echo ok" >/dev/null 2>&1; then
        log_success "SSH OK"
    else
        error_exit "SSH connection failed"
    fi
}

################################################################################
# Prepare remote environment (install docker / docker-compose / nginx)
################################################################################
prepare_remote_environment() {
    log_info "Preparing remote environment"
    local ssh_opts="-i ${SSH_KEY_PATH} ${SSH_OPTS_COMMON}"

    ssh $ssh_opts "${SSH_USERNAME}@${SERVER_IP}" bash -s <<'REMOTE' >> "$LOG_FILE" 2>&1
set -euo pipefail
sudo apt-get update -y
sudo apt-get install -y apt-transport-https ca-certificates curl gnupg lsb-release nginx || true

# Docker install (if missing)
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /usr/share/keyrings/docker-archive-keyring.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/docker-archive-keyring.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
  sudo apt-get update -y
  sudo apt-get install -y docker-ce docker-ce-cli containerd.io || true
fi

# Docker Compose (v2 plugin or legacy)
if ! docker compose version >/dev/null 2>&1 && ! command -v docker-compose >/dev/null 2>&1; then
  sudo curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m)" -o /usr/local/bin/docker-compose
  sudo chmod +x /usr/local/bin/docker-compose || true
fi

sudo usermod -aG docker "$USER" || true
sudo systemctl enable --now docker || true
sudo systemctl enable --now nginx || true
docker --version || true
REMOTE
    log_success "Remote environment prepared"
}

################################################################################
# Deploy application files and run containers
################################################################################
deploy_application() {
    log_info "Transferring files to remote and deploying"
    local ssh_target="${SSH_USERNAME}@${SERVER_IP}"
    local ssh_opts="-i ${SSH_KEY_PATH} ${SSH_OPTS_COMMON}"
    local local_dir="$(pwd)"

    # create remote dir
    ssh $ssh_opts "$ssh_target" "mkdir -p ${REMOTE_DEPLOY_DIR}" >> "$LOG_FILE" 2>&1 || error_exit "Failed to create remote dir"

    rsync -azh -e "ssh -i ${SSH_KEY_PATH} ${SSH_OPTS_COMMON}" \
        --exclude '.git' --exclude 'node_modules' --exclude '__pycache__' \
        "${local_dir}/" "${ssh_target}:${REMOTE_DEPLOY_DIR}/" >> "$LOG_FILE" 2>&1 || error_exit "rsync failed"

    # Remote deploy: prefer docker compose (v2 or v1), fallback to Dockerfile
    ssh $ssh_opts "$ssh_target" bash -s <<EOF >> "$LOG_FILE" 2>&1
set -euo pipefail
cd ${REMOTE_DEPLOY_DIR}

# stop previous deployments if present
if docker ps -a --format '{{.Names}}' | grep -q '^${PROJECT_NAME}\$'; then
  docker stop ${PROJECT_NAME} || true
  docker rm ${PROJECT_NAME} || true
fi

COMPOSE_FILE=""
if [ -f docker-compose.yml ]; then COMPOSE_FILE="docker-compose.yml"; fi
if [ -z "\$COMPOSE_FILE" ] && [ -f docker-compose.yaml ]; then COMPOSE_FILE="docker-compose.yaml"; fi

if [ -n "\$COMPOSE_FILE" ]; then
  # prefer docker compose v2 ('docker compose') if available
  if docker compose version >/dev/null 2>&1; then
    docker compose down --remove-orphans || true
    docker compose up -d --build
  else
    docker-compose down --remove-orphans || true
    docker-compose up -d --build
  fi
else
  docker build -t ${PROJECT_NAME}:latest .
  docker run -d --name ${PROJECT_NAME} -p ${APP_PORT}:${APP_PORT} --restart unless-stopped ${PROJECT_NAME}:latest
fi

# short wait, then show status
sleep 3
if docker ps --format '{{.Names}}' | grep -q '^${PROJECT_NAME}\$'; then
  echo "OK"
else
  docker logs ${PROJECT_NAME} || true
  exit 1
fi
EOF

    log_success "Application deployed on remote"
}

################################################################################
# Nginx reverse proxy config on remote
################################################################################
configure_nginx() {
    log_info "Configuring Nginx on remote"
    local ssh_opts="-i ${SSH_KEY_PATH} ${SSH_OPTS_COMMON}"
    local ssh_target="${SSH_USERNAME}@${SERVER_IP}"

    ssh $ssh_opts "$ssh_target" bash -s <<EOF >> "$LOG_FILE" 2>&1
set -euo pipefail
sudo tee /etc/nginx/sites-available/${PROJECT_NAME} >/dev/null <<'NGINXCONF'
server {
    listen 80;
    server_name _;

    location / {
        proxy_pass http://127.0.0.1:${APP_PORT};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
NGINXCONF

sudo ln -sf /etc/nginx/sites-available/${PROJECT_NAME} /etc/nginx/sites-enabled/${PROJECT_NAME}
sudo rm -f /etc/nginx/sites-enabled/default || true
sudo nginx -t
sudo systemctl reload nginx
EOF

    log_success "Nginx configured"
}

################################################################################
# Validate deployment
################################################################################
validate_deployment() {
    log_info "Validating deployment"

    local ssh_opts="-i ${SSH_KEY_PATH} ${SSH_OPTS_COMMON}"
    local ssh_target="${SSH_USERNAME}@${SERVER_IP}"

    ssh $ssh_opts "$ssh_target" "sudo systemctl is-active --quiet docker" || error_exit "Docker not active"
    ssh $ssh_opts "$ssh_target" "sudo systemctl is-active --quiet nginx" || error_exit "Nginx not active"

    # Try HTTP on remote localhost via curl
    if ssh $ssh_opts "$ssh_target" "curl -fsS http://127.0.0.1/ >/dev/null"; then
        log_success "Application reachable via Nginx"
    else
        log_warn "Application not responding on localhost:80. Check remote logs."
    fi

    log_success "Validation complete"
    log_info "External URL: http://${SERVER_IP}"
}

################################################################################
# Cleanup deployment on remote
################################################################################
cleanup_deployment() {
    log_info "Performing remote cleanup"
    local ssh_opts="-i ${SSH_KEY_PATH} ${SSH_OPTS_COMMON}"
    local ssh_target="${SSH_USERNAME}@${SERVER_IP}"

    ssh $ssh_opts "$ssh_target" bash -s <<EOF >> "$LOG_FILE" 2>&1
set -euo pipefail
if [ -d "${REMOTE_DEPLOY_DIR}" ]; then
  cd ${REMOTE_DEPLOY_DIR} || true
  docker-compose down 2>/dev/null || true
  docker stop ${PROJECT_NAME} 2>/dev/null || true
  docker rm ${PROJECT_NAME} 2>/dev/null || true
  docker rmi ${PROJECT_NAME}:latest 2>/dev/null || true
fi
sudo rm -f /etc/nginx/sites-enabled/${PROJECT_NAME} /etc/nginx/sites-available/${PROJECT_NAME} || true
sudo systemctl reload nginx || true
rm -rf ${REMOTE_DEPLOY_DIR} || true
EOF

    log_success "Remote cleanup finished"
}

################################################################################
# Main
################################################################################
main() {
    log_info "Script started. Log file: $LOG_FILE"

    require_cmd git
    require_cmd ssh
    require_cmd rsync
    require_cmd curl

    collect_parameters

    if [ "$CLEANUP_MODE" = true ]; then
        cleanup_deployment
        log_success "Cleanup completed"
        exit 0
    fi

    clone_repository
    verify_project_structure
    test_ssh_connection
    prepare_remote_environment
    deploy_application
    configure_nginx
    validate_deployment

    log_success "Deployment completed successfully"
    log_info "Log file: $LOG_FILE"
}

main "$@"
