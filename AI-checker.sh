#!/bin/bash

#################################################################################
# VM Health Check Script
# 
# This script monitors the health of a virtual machine by checking:
# - CPU usage
# - Memory usage
# - Disk space
# - System uptime
# - Process count
# - System load average
#
# Usage: ./vm-health-check.sh [--explain]
#        ./vm-health-check.sh [explain]
#
#################################################################################

set -o pipefail

# Color codes for output
RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Thresholds
CPU_THRESHOLD=80
MEMORY_THRESHOLD=85
DISK_THRESHOLD=85
LOAD_THRESHOLD=4

# Flags
EXPLAIN_MODE=false
HEALTH_STATUS="HEALTHY"
ISSUES_FOUND=()

#################################################################################
# Helper Functions
#################################################################################

print_header() {
    echo -e "${BLUE}===============================================${NC}"
    echo -e "${BLUE}       Virtual Machine Health Check Report${NC}"
    echo -e "${BLUE}===============================================${NC}"
    echo "Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "Hostname: $(hostname)"
    echo ""
}

print_section() {
    echo -e "${BLUE}---${NC} $1 ${BLUE}---${NC}"
}

check_cpu() {
    print_section "CPU Status"
    
    # Get CPU usage (average across all cores)
    local cpu_usage=$(top -bn1 | grep "Cpu(s)" | awk '{print 100 - $8}' | cut -d'.' -f1)
    
    if [ -z "$cpu_usage" ]; then
        cpu_usage="N/A"
        echo "CPU Usage: $cpu_usage (Unable to determine)"
        return 1
    fi
    
    local cpu_status="OK"
    if [ "$cpu_usage" -ge "$CPU_THRESHOLD" ]; then
        cpu_status="CRITICAL"
        HEALTH_STATUS="UNHEALTHY"
        ISSUES_FOUND+=("High CPU usage detected: ${cpu_usage}%")
        echo -e "CPU Usage: ${RED}${cpu_usage}%${NC} [CRITICAL - Above ${CPU_THRESHOLD}%]"
    elif [ "$cpu_usage" -ge $((CPU_THRESHOLD - 10)) ]; then
        cpu_status="WARNING"
        if [ "$HEALTH_STATUS" = "HEALTHY" ]; then
            HEALTH_STATUS="DEGRADED"
        fi
        ISSUES_FOUND+=("Elevated CPU usage: ${cpu_usage}%")
        echo -e "CPU Usage: ${YELLOW}${cpu_usage}%${NC} [WARNING - Approaching threshold]"
    else
        echo -e "CPU Usage: ${GREEN}${cpu_usage}%${NC} [OK]"
    fi
    
    if [ "$EXPLAIN_MODE" = true ]; then
        echo "  → CPU Load Analysis:"
        echo "    • Current usage: ${cpu_usage}%"
        echo "    • Threshold: ${CPU_THRESHOLD}%"
        echo "    • Status: $cpu_status"
        echo "    • All CPUs: $(grep -c ^processor /proc/cpuinfo)"
        if [ "$EXPLAIN_MODE" = true ] && [ -f /proc/loadavg ]; then
            local load=$(cat /proc/loadavg)
            echo "    • Load average: $load"
        fi
    fi
    echo ""
}

check_memory() {
    print_section "Memory Status"
    
    # Get memory stats from /proc/meminfo
    local mem_total=$(grep MemTotal /proc/meminfo | awk '{print $2}')
    local mem_available=$(grep MemAvailable /proc/meminfo | awk '{print $2}')
    local mem_used=$((mem_total - mem_available))
    local mem_percent=$((mem_used * 100 / mem_total))
    
    # Convert to MB for readability
    local mem_total_mb=$((mem_total / 1024))
    local mem_used_mb=$((mem_used / 1024))
    local mem_available_mb=$((mem_available / 1024))
    
    local memory_status="OK"
    if [ "$mem_percent" -ge "$MEMORY_THRESHOLD" ]; then
        memory_status="CRITICAL"
        HEALTH_STATUS="UNHEALTHY"
        ISSUES_FOUND+=("High memory usage detected: ${mem_percent}%")
        echo -e "Memory Usage: ${RED}${mem_percent}%${NC} [CRITICAL - Above ${MEMORY_THRESHOLD}%]"
    elif [ "$mem_percent" -ge $((MEMORY_THRESHOLD - 10)) ]; then
        memory_status="WARNING"
        if [ "$HEALTH_STATUS" = "HEALTHY" ]; then
            HEALTH_STATUS="DEGRADED"
        fi
        ISSUES_FOUND+=("Elevated memory usage: ${mem_percent}%")
        echo -e "Memory Usage: ${YELLOW}${mem_percent}%${NC} [WARNING - Approaching threshold]"
    else
        echo -e "Memory Usage: ${GREEN}${mem_percent}%${NC} [OK]"
    fi
    
    if [ "$EXPLAIN_MODE" = true ]; then
        echo "  → Memory Analysis:"
        echo "    • Total: ${mem_total_mb} MB"
        echo "    • Used: ${mem_used_mb} MB"
        echo "    • Available: ${mem_available_mb} MB"
        echo "    • Percentage: ${mem_percent}%"
        echo "    • Threshold: ${MEMORY_THRESHOLD}%"
        echo "    • Status: $memory_status"
    fi
    echo ""
}

check_disk() {
    print_section "Disk Space Status"
    
    # Check all mounted filesystems
    local disk_issues=0
    df -h | awk 'NR>1 {print $1, $5}' | while read filesystem usage; do
        local usage_percent=$(echo $usage | sed 's/%//')
        
        if [ "$usage_percent" -ge "$DISK_THRESHOLD" ]; then
            echo -e "  $filesystem: ${RED}${usage}${NC} [CRITICAL]"
            disk_issues=$((disk_issues + 1))
        elif [ "$usage_percent" -ge $((DISK_THRESHOLD - 10)) ]; then
            echo -e "  $filesystem: ${YELLOW}${usage}${NC} [WARNING]"
        else
            echo -e "  $filesystem: ${GREEN}${usage}${NC} [OK]"
        fi
    done
    
    # Track disk issues for overall status
    local critical_disks=$(df -h | awk 'NR>1 {print $5}' | sed 's/%//' | awk -v t="$DISK_THRESHOLD" '$1 >= t' | wc -l)
    if [ "$critical_disks" -gt 0 ]; then
        HEALTH_STATUS="UNHEALTHY"
        ISSUES_FOUND+=("High disk usage on $critical_disks filesystem(s)")
    fi
    
    if [ "$EXPLAIN_MODE" = true ]; then
        echo "  → Disk Analysis:"
        echo "    • Checking all mounted filesystems"
        echo "    • Critical threshold: ${DISK_THRESHOLD}%"
        df -h | awk 'NR>1 {printf "    • %s: %s (Used: %s, Available: %s)\n", $1, $5, $3, $4}'
    fi
    echo ""
}

check_uptime() {
    print_section "System Uptime"
    
    local uptime_seconds=$(awk '{print int($1)}' /proc/uptime)
    local days=$((uptime_seconds / 86400))
    local hours=$(( (uptime_seconds % 86400) / 3600 ))
    local minutes=$(( (uptime_seconds % 3600) / 60 ))
    
    echo -e "Uptime: ${GREEN}${days}d ${hours}h ${minutes}m${NC}"
    
    if [ "$EXPLAIN_MODE" = true ]; then
        echo "  → Uptime Details:"
        echo "    • Days: $days"
        echo "    • Hours: $hours"
        echo "    • Minutes: $minutes"
        echo "    • Total seconds: $uptime_seconds"
    fi
    echo ""
}

check_load_average() {
    print_section "System Load Average"
    
    local load_avg=$(cat /proc/loadavg | awk '{print $1}')
    local cpu_count=$(grep -c ^processor /proc/cpuinfo)
    local load_status="OK"
    
    # Compare load average to CPU count
    if (( $(echo "$load_avg > $cpu_count" | bc -l) )); then
        load_status="HIGH"
        HEALTH_STATUS="UNHEALTHY"
        ISSUES_FOUND+=("High system load: $load_avg (CPU count: $cpu_count)")
        echo -e "Load Average (1min): ${RED}${load_avg}${NC} [HIGH - Exceeds CPU count]"
    elif (( $(echo "$load_avg > $cpu_count * 0.8" | bc -l) )); then
        load_status="ELEVATED"
        if [ "$HEALTH_STATUS" = "HEALTHY" ]; then
            HEALTH_STATUS="DEGRADED"
        fi
        ISSUES_FOUND+=("Elevated system load: $load_avg")
        echo -e "Load Average (1min): ${YELLOW}${load_avg}${NC} [ELEVATED]"
    else
        echo -e "Load Average (1min): ${GREEN}${load_avg}${NC} [OK]"
    fi
    
    if [ "$EXPLAIN_MODE" = true ]; then
        local load_full=$(cat /proc/loadavg | awk '{print $1, $2, $3}')
        echo "  → Load Average Analysis:"
        echo "    • 1/5/15 minute load: $load_full"
        echo "    • CPU count: $cpu_count"
        echo "    • Status: $load_status"
        echo "    • Recommendation: Load should ideally be <= CPU count"
    fi
    echo ""
}

check_processes() {
    print_section "Process Information"
    
    local total_processes=$(ps aux | wc -l)
    local zombie_processes=$(ps aux | grep -c "[Z]")
    
    echo -e "Total Processes: ${GREEN}${total_processes}${NC}"
    
    if [ "$zombie_processes" -gt 0 ]; then
        echo -e "Zombie Processes: ${YELLOW}${zombie_processes}${NC} [WARNING]"
        if [ "$HEALTH_STATUS" = "HEALTHY" ]; then
            HEALTH_STATUS="DEGRADED"
        fi
        ISSUES_FOUND+=("Zombie processes detected: $zombie_processes")
    else
        echo -e "Zombie Processes: ${GREEN}0${NC} [OK]"
    fi
    
    if [ "$EXPLAIN_MODE" = true ]; then
        echo "  → Process Analysis:"
        echo "    • Total process count: $total_processes"
        echo "    • Zombie processes: $zombie_processes"
        echo "    • Top 5 processes by CPU usage:"
        ps aux --sort=-%cpu | head -6 | tail -5 | awk '{printf "      • %s (%s%%)\n", $11, $3}'
        echo "    • Top 5 processes by Memory usage:"
        ps aux --sort=-%mem | head -6 | tail -5 | awk '{printf "      • %s (%s%%)\n", $11, $4}'
    fi
    echo ""
}

print_summary() {
    echo ""
    echo -e "${BLUE}===============================================${NC}"
    echo -e "${BLUE}           Overall Health Status${NC}"
    echo -e "${BLUE}===============================================${NC}"
    
    if [ "$HEALTH_STATUS" = "HEALTHY" ]; then
        echo -e "Status: ${GREEN}✓ HEALTHY${NC}"
    elif [ "$HEALTH_STATUS" = "DEGRADED" ]; then
        echo -e "Status: ${YELLOW}⚠ DEGRADED${NC}"
    else
        echo -e "Status: ${RED}✗ UNHEALTHY${NC}"
    fi
    
    echo ""
    
    if [ ${#ISSUES_FOUND[@]} -eq 0 ]; then
        echo -e "${GREEN}No issues detected. System is operating normally.${NC}"
    else
        if [ "$HEALTH_STATUS" != "HEALTHY" ]; then
            echo -e "${RED}Issues Found:${NC}"
        else
            echo -e "${YELLOW}Notes:${NC}"
        fi
        for issue in "${ISSUES_FOUND[@]}"; do
            echo "  • $issue"
        done
    fi
    
    echo ""
    echo -e "${BLUE}===============================================${NC}"
    echo "Report generated: $(date '+%Y-%m-%d %H:%M:%S')"
    echo -e "${BLUE}===============================================${NC}"
    echo ""
}

show_help() {
    cat << EOF
${BLUE}VM Health Check Script${NC}

${BLUE}Usage:${NC}
    ./vm-health-check.sh                 # Run health check
    ./vm-health-check.sh --explain       # Run with detailed explanation
    ./vm-health-check.sh explain         # Alternative syntax
    ./vm-health-check.sh -h              # Show this help message
    ./vm-health-check.sh --help          # Show this help message

${BLUE}Options:${NC}
    --explain, explain      Provides detailed summary of health status
    -h, --help              Display this help message

${BLUE}Thresholds:${NC}
    CPU Usage:     ${CPU_THRESHOLD}%
    Memory Usage:  ${MEMORY_THRESHOLD}%
    Disk Usage:    ${DISK_THRESHOLD}%

${BLUE}Health Status Levels:${NC}
    ${GREEN}HEALTHY${NC}     - All systems within normal operating parameters
    ${YELLOW}DEGRADED${NC}    - Some systems approaching thresholds
    ${RED}UNHEALTHY${NC}  - Critical issues detected

${BLUE}Checks Performed:${NC}
    • CPU Usage
    • Memory Usage
    • Disk Space (all mounted filesystems)
    • System Uptime
    • System Load Average
    • Process Count
    • Zombie Process Detection

${BLUE}Examples:${NC}
    $ ./vm-health-check.sh
    $ ./vm-health-check.sh --explain
    $ ./vm-health-check.sh explain

EOF
}

#################################################################################
# Main Execution
#################################################################################

main() {
    # Parse command line arguments
    case "${1:-}" in
        --explain|explain)
            EXPLAIN_MODE=true
            ;;
        -h|--help)
            show_help
            exit 0
            ;;
        "")
            # No arguments provided
            ;;
        *)
            echo -e "${RED}Unknown argument: $1${NC}"
            echo "Use --help or -h for usage information"
            exit 1
            ;;
    esac
    
    # Print header
    print_header
    
    # Run all health checks
    check_cpu
    check_memory
    check_disk
    check_uptime
    check_load_average
    check_processes
    
    # Print summary
    print_summary
    
    # Exit with appropriate status code
    if [ "$HEALTH_STATUS" = "HEALTHY" ]; then
        exit 0
    elif [ "$HEALTH_STATUS" = "DEGRADED" ]; then
        exit 1
    else
        exit 2
    fi
}

# Run main function
main "$@"

