#!/bin/bash

init_log_style() {
	LOG_THEME=${LOG_THEME:-fancy}
	if [[ $LOG_THEME != minimal ]]; then LOG_THEME=fancy; fi
	LOG_RESET=$'\033[0m'
	LOG_DIM=$'\033[38;5;246m'
	LOG_RULE=$'\033[38;5;239m'
	LOG_RED=$'\033[1;38;5;203m'
	LOG_YELLOW=$'\033[1;38;5;221m'
	LOG_BLUE=$'\033[1;38;5;117m'
	LOG_GREEN=$'\033[1;38;5;84m'
	LOG_TITLE=$'\033[1;38;5;80m'
}

_center_text() {
	local text=$1
	local width=${2:-7}
	local len=${#text}
	local left
	local right

	if ((len >= width)); then
		printf '%s' "${text}"
		return
	fi

	left=$(((width - len) / 2))
	right=$((width - len - left))
	printf '%*s%s%*s' "${left}" '' "${text}" "${right}" ''
}

_log_line() {
	local level=$1 color=$2 stream=$3
	shift 3
	local ts="" prefix="" cell message="$*" indent
	local dim="" rule="" reset=""
	if [[ -t $stream && ${TERM:-} != dumb && -z ${NO_COLOR:-} ]]; then
		dim=$LOG_DIM rule=$LOG_RULE reset=$LOG_RESET
	else
		color=""
	fi
	if [[ $LOG_THEME == fancy && ${LOG_SHOW_TIME:-1} == 1 ]]; then
		ts=$(date '+%H:%M:%S')
	fi

	if [[ $LOG_THEME == fancy && -t $stream && ${TERM:-} != dumb ]]; then
		# Keep the message column fixed for every level, including DRYRUN.
		if [[ -n $ts ]]; then prefix="$dim$ts$reset  "; fi
		printf -v indent '%*s' "$((10 + ${#ts} + (${#ts} > 0 ? 2 : 0)))" ''
		message=${message//$'\n'/$'\n'$indent}
		printf '%s%s%-6s%s  %s│%s %s\n' "$prefix" "$color" "$level" "$reset" "$rule" "$reset" "$message" >&"$stream"
	else
		# Preserve the bracketed format for scripts that consume redirected logs.
		if [[ -n $ts ]]; then prefix="[$ts] "; fi
		cell=$(_center_text "$level" 7)
		printf '%s%s[%s]%s %s\n' "$prefix" "$color" "$cell" "$reset" "$message" >&"$stream"
	fi
}

log_rule() {
	local line
	printf -v line '%*s' "${1:-76}" ''
	printf '%s\n' "${line// /-}"
}

log_section() {
	if [[ $LOG_THEME == minimal ]]; then
		printf '\n'
		_log_line SECTION "$LOG_TITLE" 1 "$*"
	elif [[ -t 1 && ${TERM:-} != dumb ]]; then
		if [[ -n ${NO_COLOR:-} ]]; then
			printf '\n── %s\n' "$*"
		else
			printf '\n%s── %s%s\n' "$LOG_TITLE" "$*" "$LOG_RESET"
		fi
	else
		printf '\n'
		log_rule
		_log_line SECTION "$LOG_TITLE" 1 "$*"
		log_rule
	fi
}

log_info() {
	_log_line "INFO" "$LOG_DIM" 1 "$*"
}

log_step() {
	_log_line "STEP" "${LOG_BLUE}" 1 "$*"
}

log_ok() {
	_log_line "OK" "${LOG_GREEN}" 1 "$*"
}

log_warn() {
	_log_line "WARN" "${LOG_YELLOW}" 2 "$*"
}

log_error() {
	_log_line "ERROR" "${LOG_RED}" 2 "$*"
}

log_dry() {
	_log_line "DRYRUN" "${LOG_DIM}" 1 "$*"
}
