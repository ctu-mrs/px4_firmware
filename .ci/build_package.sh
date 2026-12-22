#!/bin/bash

set -e

trap 'last_command=$current_command; current_command=$BASH_COMMAND' DEBUG
trap 'echo "$0: \"${last_command}\" command failed with exit code $?"' ERR

# get the path to this script
MY_PATH=`dirname "$0"`
MY_PATH=`( cd "$MY_PATH" && pwd )`

ARTIFACTS_FOLDER=$1
BASE_IMAGE=$2
ROS_DISTRO=${ROS_DISTRO:-jazzy}

PACKAGE_PATH=/tmp/package_copy
mkdir -p $PACKAGE_PATH

cp -r $MY_PATH/.. $PACKAGE_PATH/

git config --global --add safe.directory $PACKAGE_PATH

## | ------------ detect current CPU architecture ------------- |

CPU_ARCH=$(uname -m)
if [[ "$CPU_ARCH" == "x86_64" ]]; then
  echo "$0: detected amd64 architecture"
  ARCH="amd64"
else
  echo "$0: amd64 architecture not detected, assuming arm64"
  ARCH="arm64"
fi

## | ---------------- check if we are on a tag ---------------- |

cd $PACKAGE_PATH
GIT_TAG=$(git describe --exact-match --tags HEAD || echo "")

if [[ "$GIT_TAG" == "" ]]; then
  echo "$0: git tag not recognized! PX4 requires the current commit to be tagged with, e.g., v1.18.0-dev tag."
  exit 1
fi

## | ------------------ install dependencies ------------------ |

sudo apt-get -y update
sudo apt-get -y install dpkg-dev python3-pandas python3-numpy

# PX4-specific dependency
RUNS_IN_DOCKER=true $PACKAGE_PATH/Tools/setup/ubuntu.sh --no-nuttx --no-sim-tools

# gz_bridge links Gazebo from the ROS vendor packages, matching the distro's Gazebo (Harmonic on Jazzy, Jetty on Lyrical)
sudo apt-get -y install ros-${ROS_DISTRO}-gz-transport-vendor ros-${ROS_DISTRO}-gz-msgs-vendor

## | ----------- prepare and build colcon workspace ----------- |

WORKSPACE_PATH=/tmp/workspace

mkdir -p $WORKSPACE_PATH/src

source /opt/ros/${ROS_DISTRO}/setup.bash

ln -sf $PACKAGE_PATH $WORKSPACE_PATH/src/px4

cd $WORKSPACE_PATH

colcon build --cmake-args -DCMAKE_BUILD_TYPE=Release

## | -------- extract build artefacts into deb package -------- |

TMP_PATH=/tmp/px4

mkdir -p $TMP_PATH/package/DEBIAN
mkdir -p $TMP_PATH/package/opt/ros/${ROS_DISTRO}

cp -r $WORKSPACE_PATH/install/px4/* $TMP_PATH/package/opt/ros/${ROS_DISTRO}/.

# extract package version
VERSION=$(cat $PACKAGE_PATH/package.xml | grep '<version>' | sed -e 's/\s*<\/*version>//g')
echo "$0: Detected version $VERSION"

echo "Package: ros-${ROS_DISTRO}-px4
Version: $VERSION
Architecture: $ARCH
Depends: ros-${ROS_DISTRO}-gz-transport-vendor, ros-${ROS_DISTRO}-gz-msgs-vendor
Maintainer: Tomas Baca <tomas.baca@fel.cvut.cz>
Description: PX4" > $TMP_PATH/package/DEBIAN/control

cd $TMP_PATH

dpkg-deb --build --root-owner-group package
dpkg-name package.deb

mv *.deb $ARTIFACTS_FOLDER/
