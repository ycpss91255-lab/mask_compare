#!/usr/bin/env bash
if [[ -f /opt/app/install/setup.bash ]]; then
  set +u
  source "/opt/ros/${ROS_DISTRO}/setup.bash" --
  source /opt/interfaces/install/setup.bash --
  source /opt/app/install/setup.bash --
  set -u
fi
