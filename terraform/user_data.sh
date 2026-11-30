#!/bin/bash
# Minimal first-boot script for the NovaBank lab box (Amazon Linux 2023, ARM64).
# The application itself is installed step by step over Session Manager,
# the "traditional" way: OS packages + systemd + Nginx, no containers.
# Log: /var/log/novabank-bootstrap.log   Done marker: /var/lib/novabank-bootstrap.done
set -euxo pipefail
exec > >(tee -a /var/log/novabank-bootstrap.log) 2>&1

dnf -y update
dnf -y install git
touch /var/lib/novabank-bootstrap.done
