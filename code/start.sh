set -eu
if ! /opt/venv/bin/python -c 'import boto3' 2>/dev/null; then
 export DEBIAN_FRONTEND=noninteractive
 apt-get -o Acquire::Retries=3 update
 apt-get -o DPkg::Lock::Timeout=180 install -y python3-venv
 python3 -m venv /opt/venv
 /opt/venv/bin/pip install boto3==1.35.99
fi
exec /opt/venv/bin/python -u /opt/worker.py
