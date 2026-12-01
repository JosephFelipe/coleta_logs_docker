#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Coleta dinâmica de logs de containers Docker + Snapshot do ambiente
# Uso:
#   ./coleta_logs_docker.sh           -> Coleta o histórico completo de logs
#   ./coleta_logs_docker.sh 2h        -> (Opcional) Filtra últimas 2 horas (--since)
# ==============================================================================

SINCE_FILTER="${1:-}"

if [[ "$SINCE_FILTER" == "-h" || "$SINCE_FILTER" == "--help" ]]; then
    echo "Uso: $0 [janela_de_tempo_opcional]"
    echo "Exemplos:"
    echo "  $0        # Coleta todos os logs disponíveis"
    echo "  $0 2h     # Coleta logs das últimas 2 horas"
    echo "  $0 30m    # Coleta logs dos últimos 30 minutos"
    exit 0
fi

# Configurações gerais
OUTPUT_DIR="/tmp"
KEEP_LAST=5
HOST_NAME="$(hostname -s 2>/dev/null || hostname)"
TIMESTAMP="$(date +'%Y-%m-%d_%H-%M-%S')"
PREFIX="logs_docker_${HOST_NAME}"
ARCHIVE_BASE="${PREFIX}_${TIMESTAMP}"

# Validações iniciais
if ! command -v docker >/dev/null 2>&1; then
    echo "[ERRO] Comando 'docker' não encontrado neste servidor." >&2
    exit 1
fi

if ! docker info >/dev/null 2>&1; then
    echo "[ERRO] Sem permissão ou daemon Docker indisponível. Tente executar com 'sudo'." >&2
    exit 1
fi

# Diretório temporário com limpeza garantida mesmo em caso de erro ou Ctrl+C
WORKDIR="$(mktemp -d "${OUTPUT_DIR}/coleta_docker_XXXXXX")"
BUNDLE_DIR="${WORKDIR}/${ARCHIVE_BASE}"
mkdir -p "$BUNDLE_DIR"
trap 'rm -rf "$WORKDIR"' EXIT

SNAPSHOT_FILE="${BUNDLE_DIR}/00_snapshot_ambiente.txt"

echo "[*] Iniciando coleta no host: ${HOST_NAME}"

# Descoberta dinâmica de todos os containers (ativos e parados)
mapfile -t CONTAINERS < <(docker ps -a --format '{{.Names}}' | sort)

# 1. Snapshot do ambiente
echo "[*] Gerando snapshot do ambiente..."
{
    echo "======================================================================"
    echo "SNAPSHOT DO AMBIENTE - ${HOST_NAME}"
    echo "Data/Hora Local : $(date '+%Y-%m-%d %H:%M:%S %Z')"
    echo "Data/Hora UTC   : $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo "Filtro de Logs  : ${SINCE_FILTER:-completo (sem filtro)}"
    echo "Containers      : ${#CONTAINERS[@]}"
    echo "======================================================================"
    echo ""
    echo "--- UPTIME E KERNEL ---"
    uptime || true
    uname -a || true
    echo ""
    echo "--- MEMÓRIA (free -h) ---"
    free -h || true
    echo ""
    echo "--- DISCO (df -h) ---"
    df -h || true
    echo ""
    echo "--- DOCKER SYSTEM DF ---"
    docker system df || true
    echo ""
    echo "--- CONTAINERS (docker ps -a) ---"
    docker ps -a || true
    echo ""
    echo "--- CONSUMO ATUAL (docker stats --no-stream) ---"
    docker stats --no-stream || true
    echo ""
    echo "--- SAÚDE, RESTARTS E OOMKILLED ---"
    if (( ${#CONTAINERS[@]} > 0 )); then
        docker inspect \
            --format '{{.Name}} | Status={{.State.Status}} | Restarts={{.RestartCount}} | ExitCode={{.State.ExitCode}} | OOMKilled={{.State.OOMKilled}} | StartedAt={{.State.StartedAt}} | FinishedAt={{.State.FinishedAt}}' \
            "${CONTAINERS[@]}" | sed 's|^/||' || true
    else
        echo "Nenhum container encontrado."
    fi
} > "$SNAPSHOT_FILE" 2>&1

# 2. Coleta individual dos logs (stdout + stderr com timestamps)
if (( ${#CONTAINERS[@]} == 0 )); then
    echo "[!] Nenhum container encontrado no 'docker ps -a'. Apenas o snapshot será empacotado."
else
    echo "[*] Coletando logs de ${#CONTAINERS[@]} containers..."
    for container in "${CONTAINERS[@]}"; do
        safe_name="${container//\//_}"
        log_file="${BUNDLE_DIR}/${safe_name}.txt"
        echo "    -> ${container}"

        if [[ -n "$SINCE_FILTER" ]]; then
            if ! docker logs -t --since "$SINCE_FILTER" "$container" > "$log_file" 2>&1; then
                echo "[AVISO] Falha ao coletar logs de '${container}'." >> "$log_file"
                echo "[AVISO] Falha ao coletar logs de '${container}'." >> "$SNAPSHOT_FILE"
            fi
        else
            if ! docker logs -t "$container" > "$log_file" 2>&1; then
                echo "[AVISO] Falha ao coletar logs de '${container}'." >> "$log_file"
                echo "[AVISO] Falha ao coletar logs de '${container}'." >> "$SNAPSHOT_FILE"
            fi
        fi
    done
fi

# 3. Compactação (.zip padrão, com fallback para .tar.gz)
echo "[*] Compactando arquivos..."
if command -v zip >/dev/null 2>&1; then
    FINAL_ARCHIVE="${OUTPUT_DIR}/${ARCHIVE_BASE}.zip"
    (cd "$WORKDIR" && zip -r -q "$FINAL_ARCHIVE" "$ARCHIVE_BASE")
else
    echo "[!] Utilitário 'zip' não encontrado. Usando fallback para '.tar.gz'."
    FINAL_ARCHIVE="${OUTPUT_DIR}/${ARCHIVE_BASE}.tar.gz"
    tar -czf "$FINAL_ARCHIVE" -C "$WORKDIR" "$ARCHIVE_BASE"
fi

# Ajusta dono (quando executado com sudo) e restringe permissão para leitura segura via scp
SSH_USER="${SUDO_USER:-$(whoami)}"
if [[ -n "${SUDO_USER:-}" ]]; then
    chown "${SUDO_USER}" "$FINAL_ARCHIVE" 2>/dev/null || true
fi
chmod 600 "$FINAL_ARCHIVE"

# 4. Rotação em /tmp: mantém apenas os últimos N arquivos deste host
shopt -s nullglob
EXISTING_ARCHIVES=("${OUTPUT_DIR}/${PREFIX}_"*.zip "${OUTPUT_DIR}/${PREFIX}_"*.tar.gz)
shopt -u nullglob

REMOVED_COUNT=0
if (( ${#EXISTING_ARCHIVES[@]} > KEEP_LAST )); then
    mapfile -t SORTED_ARCHIVES < <(printf '%s\n' "${EXISTING_ARCHIVES[@]}" | sort -r)
    for (( i=KEEP_LAST; i<${#SORTED_ARCHIVES[@]}; i++ )); do
        rm -f "${SORTED_ARCHIVES[$i]}"
        REMOVED_COUNT=$((REMOVED_COUNT + 1))
    done
fi

ARCHIVE_SIZE="$(du -h "$FINAL_ARCHIVE" | awk '{print $1}')"
HOST_IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
HOST_IP="${HOST_IP:-<IP_DO_SERVIDOR>}"

echo ""
echo "======================================================================"
echo "[+] Coleta concluída com sucesso!"
echo "    Arquivo gerado : ${FINAL_ARCHIVE} (${ARCHIVE_SIZE})"
echo "    Containers     : ${#CONTAINERS[@]}"
echo "    Retenção (/tmp): mantidos até ${KEEP_LAST} pacotes (removidos agora: ${REMOVED_COUNT})"
echo ""
echo "Comando SCP para baixar na sua máquina:"
echo "  scp ${SSH_USER}@${HOST_IP}:${FINAL_ARCHIVE} ."
echo "======================================================================"
