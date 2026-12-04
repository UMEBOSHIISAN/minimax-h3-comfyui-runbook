# Example configuration. Copy to config.sh and edit for your environment:
#     cp scripts/config.example.sh scripts/config.sh
# The scripts do not read config.sh by themselves. Load it into the shell
# before running them, in the same shell session:
#     source scripts/config.sh
# Nothing in this repository contains real hostnames, addresses or accounts;
# every environment-specific value lives in your local config.sh (gitignored).

# ComfyUI API endpoint as seen from where the scripts run.
# If you run the scripts on the GPU host itself, localhost is fine.
export COMFY_API_BASE="http://127.0.0.1:8188"

# --- Remote execution (optional) -------------------------------------------
# The reference setup runs ComfyUI on a GPU host reached through a jump host
# (nested SSH). Adapt to your own access route; keep real values out of git.
#
# Example wrapper used to run a command on the GPU host via the jump host:
#   ssh <JUMP_HOST_ALIAS> 'ssh <USER>@<GPU_HOST> "<command>"'
#
# export SSH_JUMP="<JUMP_HOST_ALIAS>"
# export SSH_GPU="<USER>@<GPU_HOST>"

# Directory on the GPU host where ComfyUI writes generated videos
# (ComfyUI's output/ plus the workflow's filename_prefix).
# export COMFY_OUTPUT_DIR="<COMFYUI_DIR>/output"
