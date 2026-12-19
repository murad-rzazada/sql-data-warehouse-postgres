# Setup on Windows: WSL2 + Ubuntu + Docker Engine

How this project's development environment was built on a Windows 11 laptop.
On Linux, skip to step 4.

**Requirements:** Windows 10/11, virtualization enabled in BIOS, 16 GB RAM recommended, admin rights (once, for WSL).

## 1. WSL2 and Ubuntu
In PowerShell (Admin):
```powershell
wsl --list --online
wsl --install --web-download -d Ubuntu
```
Restart Windows, then create a Linux user when Ubuntu opens.
`--web-download` installs from GitHub instead of the Microsoft Store (useful on corporate networks).

## 2. Limit WSL memory
`C:\Users\<you>\.wslconfig`:
```ini
[wsl2]
memory=10GB
processors=4
swap=4GB

[experimental]
autoMemoryReclaim=gradual
```
Apply with `wsl --shutdown`, check in Ubuntu with `free -h`.

## 3. Update Ubuntu
```bash
sudo apt update && sudo apt upgrade -y
```

## 4. Docker Engine (not Docker Desktop)
Docker Engine is open source (Apache 2.0); Docker Desktop requires a paid subscription in larger organizations.
Official guide: https://docs.docker.com/engine/install/ubuntu/
```bash
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
printf 'Types: deb\nURIs: https://download.docker.com/linux/ubuntu\nSuites: %s\nComponents: stable\nSigned-By: /etc/apt/keyrings/docker.asc\n' \
  "$(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")" | sudo tee /etc/apt/sources.list.d/docker.sources
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker $USER      # use docker without sudo; then run `wsl --shutdown` and reopen Ubuntu
docker run hello-world
docker compose version
```

## 5. Git and SSH
```bash
git config --global user.name "Your Name"
git config --global user.email "<id>+<user>@users.noreply.github.com"
git config --global init.defaultBranch main
ssh-keygen -t ed25519 -C "<machine-name>"
cat ~/.ssh/id_ed25519.pub        # add at https://github.com/settings/keys
ssh -T git@github.com
```
Optional: `sudo apt install -y keychain` and add
`eval "$(keychain --eval --quiet ~/.ssh/id_ed25519)"` to `~/.bashrc` to type the passphrase once per session.

## 6. Clone into the Linux file system
```bash
mkdir -p ~/projects && cd ~/projects
git clone git@github.com:murad-rzazada/sql-data-warehouse-postgres.git
cd sql-data-warehouse-postgres
code .        # VS Code with the WSL extension
```
Keep projects under `~/` (Linux), not `/mnt/c/...` (Windows): Docker and Git are much faster there.
Then follow **Quick start** in the [README](../README.md).

## Troubleshooting
| Problem | Fix |
|---|---|
| `Invalid distribution name` | Use a name from `wsl --list --online` (e.g. `Ubuntu`) |
| WSL or Windows Update stuck at 0% | Restart after enabling Virtual Machine Platform; try another network |
| `password authentication failed` after changing `.env` | `POSTGRES_PASSWORD` applies only when the volume is created. Reset: `docker compose down -v && docker compose up -d` (deletes the local database) |
| `bad interpreter` in `01_init.sh` | Windows line endings; `.gitattributes` keeps `*.sh` as LF |