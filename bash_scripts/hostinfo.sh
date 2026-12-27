
set -u

# ---------------------------------------------------------------------------
# Справка
# ---------------------------------------------------------------------------
usage() {
    cat <<EOF
Использование: $(basename "$0") [ПАРАМЕТРЫ]



Параметры:
  --host    Вывести информацию о хосте:
              - количество ядер CPU
              - объём оперативной памяти (всего/использовано)
              - информация о дисках (размер, свободно %, ошибки)
              - средняя загрузка системы (load average)
              - текущее время в системе
              - время работы системы (uptime)
              - сетевые интерфейсы (статус, IP, пакеты, ошибки)
              - слушающиеся порты
  --user    Вывести информацию о пользователях:
              - список пользователей в системе
              - список root-пользователей
              - список залогиненных пользователей
  --help    Показать эту справку

Если скрипт запущен без параметров, выводится эта же справка.
EOF
}

# ---------------------------------------------------------------------------
# Вспомогательные функции
# ---------------------------------------------------------------------------
section() {
    echo
    echo "============================================================"
    echo "  $1"
    echo "============================================================"
}

subsection() {
    echo
    echo "--- $1 ---"
}

# ---------------------------------------------------------------------------
# Информация о хосте
# ---------------------------------------------------------------------------
info_host() {
    # --- Ядра CPU -----------------------------------------------------------
    section "ХОСТ"
    subsection "Количество ядер CPU"
    local cores
    if command -v nproc >/dev/null 2>&1; then
        cores=$(nproc)
    else
        cores=$(grep -c '^processor' /proc/cpuinfo)
    fi
    echo "Ядер CPU: $cores"

    # --- Оперативная память -------------------------------------------------
    subsection "Оперативная память"
    if [[ -r /proc/meminfo ]]; then
        local mem_total mem_avail mem_used
        mem_total=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
        mem_avail=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
        # Если MemAvailable отсутствует (старые ядра) — считаем через MemFree+Buffers+Cached
        if [[ -z "$mem_avail" ]]; then
            mem_avail=$(awk '/^MemFree:/ {f=$2} /^Buffers:/ {b=$2} /^Cached:/ {c=$2} END {print f+b+c}' /proc/meminfo)
        fi
        mem_used=$((mem_total - mem_avail))
        printf "Всего:        %d kB (%.2f GiB)\n" "$mem_total" "$(awk -v v="$mem_total" 'BEGIN{printf "%.2f", v/1024/1024}')"
        printf "Использовано: %d kB (%.2f GiB)\n" "$mem_used"  "$(awk -v v="$mem_used"  'BEGIN{printf "%.2f", v/1024/1024}')"
        printf "Доступно:     %d kB (%.2f GiB)\n" "$mem_avail" "$(awk -v v="$mem_avail" 'BEGIN{printf "%.2f", v/1024/1024}')"
    else
        echo "Файл /proc/meminfo недоступен"
    fi

    # --- Диски --------------------------------------------------------------
    subsection "Диски"
    if command -v lsblk >/dev/null 2>&1; then
        lsblk -o NAME,SIZE,TYPE,MOUNTPOINT 2>/dev/null
    else
        echo "Команда lsblk недоступна, вывод df:"
        df -h
    fi

    echo
    echo "Использование файловых систем (свободно %):"
    df -hP -x tmpfs -x devtmpfs 2>/dev/null | awk '
        NR==1 {printf "%-20s %8s %8s %8s %6s %s\n", $1, "Размер", "Занято", "Свободно", "Своб%", "Точка монтирования"; next}
        {printf "%-20s %8s %8s %8s %6s %s\n", $1, $2, $3, $4, $5, $6}
    '

    echo
    echo "Ошибки по дискам (из /proc/diskstats):"
    if [[ -r /proc/diskstats ]]; then
        # Поля diskstats: major minor name reads ... read_errors ... writes ... write_errors ...
        # Поля 4 — прочитано, 7 — ошибок чтения, 8 — записано, 11 — ошибок записи
        awk '
            {
                name=$3
                # пропускаем разделы/loop-устройства для краткости
                if (name ~ /^(loop|ram|sr)/) next
                read_err=$7
                write_err=$11
                if (read_err+write_err > 0)
                    printf "%-15s ошибок чтения: %s, ошибок записи: %s\n", name, read_err, write_err
            }
        ' /proc/diskstats
        echo "(диски без ошибок не отображаются)"
    else
        echo "/proc/diskstats недоступен"
    fi

    # --- Load average -------------------------------------------------------
    subsection "Средняя загрузка системы (load average)"
    if [[ -r /proc/loadavg ]]; then
        local la1 la5 la15
        read -r la1 la5 la15 _ < /proc/loadavg
        echo "За 1 мин: $la1 | За 5 мин: $la5 | За 15 мин: $la15"
    else
        echo "/proc/loadavg недоступен"
    fi

    # --- Текущее время ------------------------------------------------------
    subsection "Текущее время в системе"
    date '+%Y-%m-%d %H:%M:%S %Z'

    # --- Uptime -------------------------------------------------------------
    subsection "Время работы системы (uptime)"
    if [[ -r /proc/uptime ]]; then
        local up_sec
        up_sec=$(awk '{print int($1)}' /proc/uptime)
        local days=$((up_sec / 86400))
        local hours=$(((up_sec % 86400) / 3600))
        local mins=$(((up_sec % 3600) / 60))
        local secs=$((up_sec % 60))
        printf "Uptime: %d д %02d:%02d:%02d (%d секунд)\n" \
            "$days" "$hours" "$mins" "$secs" "$up_sec"
    else
        echo "/proc/uptime недоступен"
    fi

    # --- Сетевые интерфейсы -------------------------------------------------
    subsection "Сетевые интерфейсы"
    if command -v ip >/dev/null 2>&1; then
        ip -o link show 2>/dev/null | awk -F': ' '{print $2}' | while read -r iface; do
            local state ip_addr
            state=$(ip -o link show dev "$iface" 2>/dev/null | grep -o 'state [A-Z]*' | awk '{print $2}')
            ip_addr=$(ip -o -4 addr show dev "$iface" 2>/dev/null | awk '{print $4}' | paste -sd ',' -)
            [[ -z "$ip_addr" ]] && ip_addr="(нет IPv4)"
            printf "%-12s статус: %-8s IP: %s\n" "$iface" "${state:-UNKNOWN}" "$ip_addr"
        done
    else
        echo "Команда ip недоступна"
    fi

    echo
    echo "Статистика по интерфейсам (из /proc/net/dev):"
    if [[ -r /proc/net/dev ]]; then
        printf "%-12s %12s %10s %10s %10s %12s %10s\n" \
            "Интерфейс" "RX пакеты" "RX ошибки" "TX пакеты" "TX ошибки" "RX байт" "TX байт"
        awk 'NR>2 {
                gsub(":", " ", $1);
                iface=$1
                if (iface == "lo") next
                rx_bytes=$2; rx_packets=$3; rx_errs=$4
                tx_bytes=$10; tx_packets=$11; tx_errs=$12
                printf "%-12s %12s %10s %10s %10s %12s %10s\n", \
                    iface, rx_packets, rx_errs, tx_packets, tx_errs, rx_bytes, tx_bytes
            }' /proc/net/dev
    else
        echo "/proc/net/dev недоступен"
    fi

    # --- Слушающиеся порты --------------------------------------------------
    subsection "Слушающиеся порты"
    if command -v ss >/dev/null 2>&1; then
        ss -tulnp 2>/dev/null
    elif command -v netstat >/dev/null 2>&1; then
        netstat -tulnp 2>/dev/null
    elif command -v lsof >/dev/null 2>&1; then
        if [[ $EUID -eq 0 ]]; then
            lsof -i -P -n 2>/dev/null | grep LISTEN
        else
            echo "(для lsof требуются права root; показываются только свои процессы)"
            lsof -i -P -n 2>/dev/null | grep LISTEN
        fi
    else
        echo "Ни ss, ни netstat, ни lsof не установлены"
    fi
}

# ---------------------------------------------------------------------------
# Информация о пользователях
# ---------------------------------------------------------------------------
info_user() {
    section "ПОЛЬЗОВАТЕЛИ"

    # --- Список пользователей ----------------------------------------------
    subsection "Список пользователей в системе (из /etc/passwd)"
    if [[ -r /etc/passwd ]]; then
        awk -F: '{printf "%-20s UID=%-6s GID=%-6s HOME=%s SHELL=%s\n", $1, $3, $4, $6, $7}' /etc/passwd
    else
        echo "/etc/passwd недоступен"
    fi

    # --- Root-пользователи --------------------------------------------------
    subsection "Пользователи с UID 0 (root-пользователи)"
    if [[ -r /etc/passwd ]]; then
        local roots
        roots=$(awk -F: '$3 == 0 {print $1}' /etc/passwd)
        if [[ -n "$roots" ]]; then
            echo "$roots"
        else
            echo "Не найдено"
        fi
    else
        echo "/etc/passwd недоступен"
    fi

    # --- Залогиненные пользователи -----------------------------------------
    subsection "Залогиненные пользователи (на момент запуска)"
    if command -v who >/dev/null 2>&1; then
        local logged
        logged=$(who 2>/dev/null)
        if [[ -n "$logged" ]]; then
            echo "$logged"
        else
            echo "Залогиненных пользователей нет"
        fi
    else
        echo "Команда who недоступна"
    fi
}

# ---------------------------------------------------------------------------
# Разбор аргументов через GNU getopt
# ---------------------------------------------------------------------------
DO_HOST=0
DO_USER=0
SHOW_HELP=0

if ! getopt -T >/dev/null 2>&1; then
    :
elif [[ $? -ne 4 ]]; then
    echo "Внимание: используется не GNU getopt" >&2
fi


PARSED=$(getopt --options "" \
                --longoptions "host,user,help" \
                --name "$(basename "$0")" -- "$@")
if [[ $? -ne 0 ]]; then
    usage
    exit 2
fi
eval set -- "$PARSED"

while true; do
    case "$1" in
        --host)
            DO_HOST=1
            shift
            ;;
        --user)
            DO_USER=1
            shift
            ;;
        --help)
            SHOW_HELP=1
            shift
            ;;
        --)
            shift
            break
            ;;
        *)
            usage
            exit 2
            ;;
    esac
done


if [[ $# -gt 0 ]]; then
    echo "Неожиданные аргументы: $*" >&2
    usage
    exit 2
fi


if [[ $DO_HOST -eq 0 && $DO_USER -eq 0 ]]; then
    SHOW_HELP=1
fi

if [[ $SHOW_HELP -eq 1 ]]; then
    usage
    exit 0
fi

[[ $DO_HOST -eq 1 ]] && info_host
[[ $DO_USER -eq 1 ]] && info_user

exit 0