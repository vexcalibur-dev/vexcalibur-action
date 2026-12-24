#!/bin/bash -p
set -euo pipefail

package_spec="${VEXCALIBUR_PACKAGE_SPEC:-}"
allow_development_package_spec="${VEXCALIBUR_ALLOW_DEVELOPMENT_PACKAGE_SPEC:-false}"
constraints_file="${VEXCALIBUR_CONSTRAINTS_FILE:-}"
if [[ -v VEXCALIBUR_ARGS ]]; then
  raw_cli_args="$VEXCALIBUR_ARGS"
else
  raw_cli_args="--help"
fi
runner_temp="${RUNNER_TEMP:-}"
python_bin="${VEXCALIBUR_PYTHON:-}"
github_output="${GITHUB_OUTPUT:-}"
runtime_lock="$GITHUB_ACTION_PATH/requirements-runtime.txt"
locked_spec=""
cli_args=()
generate_command_index=-1
action_work_dir=""
execution_report_path=""
pip_cache_dir=""
venv_dir=""
venv_python=""
vexcalibur_bin=""

export -n package_spec allow_development_package_spec constraints_file raw_cli_args
export -n runner_temp python_bin github_output runtime_lock locked_spec action_work_dir execution_report_path
export -n pip_cache_dir venv_dir venv_python vexcalibur_bin generate_command_index
unset VEXCALIBUR_ARGS VEXCALIBUR_PURLS args purls
unset GITHUB_OUTPUT

is_true() {
  [[ "$1" == "true" ]]
}

unset_python_tool_env() {
  local env_name
  while IFS= read -r env_name; do
    case "$env_name" in
      PYTHON*|PIP_*|PIPX_*)
        unset "$env_name"
        ;;
    esac
  done < <(compgen -e)
}

# Reads the Vexcalibur requirement that the action's own lock pins.
read_locked_spec() {
  local requirement
  if [[ -f "$runtime_lock" && -r "$runtime_lock" ]]; then
    while read -r requirement _; do
      if [[ "$requirement" == vexcalibur==* ]]; then
        locked_spec="$requirement"
        return
      fi
    done <"$runtime_lock"
  fi

  echo "the action's dependency lock is missing or not readable: $runtime_lock" >&2
  exit 2
}

validate_package_spec() {
  if is_true "$allow_development_package_spec"; then
    return
  fi

  if [[ "$package_spec" =~ ^vexcalibur==[0-9][0-9A-Za-z.!+_-]*$ ]]; then
    return
  fi

  echo "package-spec must be an exact Vexcalibur release such as vexcalibur==0.1.1" >&2
  echo "set allow-development-package-spec to true only for development workflows" >&2
  exit 2
}

validate_constraints_file() {
  if [[ -z "$constraints_file" ]]; then
    return
  fi

  if [[ "$constraints_file" != /* ]]; then
    echo "constraints-file must be an absolute path: $constraints_file" >&2
    exit 2
  fi

  if [[ ! -f "$constraints_file" || ! -r "$constraints_file" ]]; then
    echo "constraints-file does not exist or is not readable: $constraints_file" >&2
    exit 2
  fi
}

read_cli_args() {
  local arg_line
  cli_args=()
  while IFS= read -r arg_line || [[ -n "$arg_line" ]]; do
    arg_line="${arg_line%$'\r'}"
    if [[ -n "$arg_line" ]]; then
      cli_args+=("$arg_line")
    fi
  done <<<"$raw_cli_args"
}

configure_venv_paths() {
  if [[ -z "$runner_temp" ]]; then
    echo "RUNNER_TEMP is required to isolate the Vexcalibur installation" >&2
    exit 2
  fi

  if [[ -z "$python_bin" ]]; then
    echo "VEXCALIBUR_PYTHON is required from actions/setup-python" >&2
    exit 2
  fi

  if [[ ! -x "$python_bin" ]]; then
    echo "VEXCALIBUR_PYTHON is not executable: $python_bin" >&2
    exit 2
  fi

  action_work_dir="$("$python_bin" -I -c '
from pathlib import Path
import sys
import tempfile

runner_temp = Path(sys.argv[1])
runner_temp.mkdir(parents=True, exist_ok=True)
action_work_dir = Path(tempfile.mkdtemp(prefix="vexcalibur-action.", dir=runner_temp))
(action_work_dir / "pip-cache").mkdir()
print(action_work_dir)
' "$runner_temp")"
  pip_cache_dir="$action_work_dir/pip-cache"
  venv_dir="$action_work_dir/venv"
}

resolve_vexcalibur_bin() {
  if [[ -x "$venv_dir/bin/vexcalibur" ]]; then
    printf '%s\n' "$venv_dir/bin/vexcalibur"
    return
  fi

  echo "vexcalibur executable was not found after installation" >&2
  exit 127
}

create_execution_report_path() {
  "$python_bin" -I -c '
from pathlib import Path
import sys
import tempfile

report_dir = Path(tempfile.mkdtemp(prefix="report.", dir=sys.argv[1]))
print(report_dir / "execution-report.json")
' "$action_work_dir"
}

supports_execution_report() {
  if [[ "${cli_args[0]:-}" == "generate" ]]; then
    generate_command_index=0
  elif [[ "${cli_args[0]:-}" == "--" && "${cli_args[1]:-}" == "generate" ]]; then
    generate_command_index=1
  else
    return 1
  fi

  local probe_status=0
  "$venv_python" -I \
    "$GITHUB_ACTION_PATH/scripts/check-execution-report-support.py" ||
    probe_status=$?
  if [[ "$probe_status" -eq 0 ]]; then
    validate_managed_report_args
    if has_help_token; then
      return 1
    fi
    return 0
  fi
  if [[ "$probe_status" -eq 1 ]]; then
    return 1
  fi
  exit "$probe_status"
}

validate_managed_report_args() {
  local argument
  for argument in "${cli_args[@]:$((generate_command_index + 1))}"; do
    if [[ "$argument" == "--execution-report" || "$argument" == --execution-report=* ]]; then
      printf '%s\n' 'VEXCALIBUR_ARGS must not set the action-managed --execution-report option' >&2
      exit 2
    fi
  done
}

has_help_token() {
  local argument
  for argument in "${cli_args[@]:$((generate_command_index + 1))}"; do
    case "$argument" in
      --)
        return 1
        ;;
      --help)
        return 0
        ;;
    esac
  done
  return 1
}

publish_execution_report() {
  local publisher_args=(
    --report
    "$execution_report_path"
  )
  if [[ -n "$github_output" ]]; then
    publisher_args=(
      --github-output
      "$github_output"
      "${publisher_args[@]}"
    )
  fi
  "$python_bin" -I "$GITHUB_ACTION_PATH/scripts/publish-execution-report.py" \
    "${publisher_args[@]}"
}

read_locked_spec
if [[ -z "$package_spec" ]]; then
  package_spec="$locked_spec"
fi
validate_package_spec
validate_constraints_file
read_cli_args

unset_python_tool_env
configure_venv_paths
cd "$action_work_dir"
"$python_bin" -I -m venv "$venv_dir"
venv_python="$venv_dir/bin/python"
pip_install_args=(--isolated --no-cache-dir install)
if [[ -n "$constraints_file" ]]; then
  pip_install_args+=(--constraint "$constraints_file" "$package_spec")
elif [[ "$package_spec" == "$locked_spec" ]]; then
  pip_install_args+=(--only-binary=:all: --require-hashes --requirement "$runtime_lock")
else
  if ! is_true "$allow_development_package_spec"; then
    echo "::warning title=Unpinned Vexcalibur dependencies::This action release has no dependency lock for the requested package-spec, so pip chooses the dependency versions. Omit package-spec to use the locked release, or set constraints-file."
  fi
  pip_install_args+=("$package_spec")
fi
PIP_CONFIG_FILE=/dev/null PIP_CACHE_DIR="$pip_cache_dir" "$venv_python" -I -m pip "${pip_install_args[@]}"

vexcalibur_bin="$(resolve_vexcalibur_bin)"
if supports_execution_report; then
  execution_report_path="$(create_execution_report_path)"
  command_prefix_length=$((generate_command_index + 1))
  managed_cli_args=(
    "${cli_args[@]:0:command_prefix_length}"
    "--execution-report"
    "$execution_report_path"
    "${cli_args[@]:command_prefix_length}"
  )
  "$vexcalibur_bin" "${managed_cli_args[@]}"
  publish_execution_report
else
  "$vexcalibur_bin" "${cli_args[@]}"
fi
