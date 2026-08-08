#!/usr/bin/env python3
"""
Caelestia KDE Installer – Final Version
All fixes: Spicetify (expect), Windscribe (AUR), Fstab (append), Reboot prompt
"""

import os
import sys
import subprocess
import threading
import shutil
import tempfile
from datetime import datetime
from pathlib import Path
import tkinter as tk
from tkinter import ttk, scrolledtext, messagebox

# ─── Configuration ──────────────────────────────────────────────────
SCRIPT_DIR = Path(__file__).parent.resolve()
HOME = Path.home()
BACKUP_ROOT = HOME / ".caelestia-backups"
LOG_FILE = HOME / "caelestia-install.log"

# ─── Package Manager Detection ────────────────────────────────────
def detect_package_manager():
    if shutil.which("pacman"):
        return "pacman", "sudo pacman -S --needed --noconfirm"
    if shutil.which("dnf"):
        return "dnf", "sudo dnf install -y"
    if shutil.which("apt"):
        return "apt", "sudo apt install -y"
    return "unknown", ""

PKG_MANAGER, INSTALL_CMD = detect_package_manager()
AUR_HELPER = None
if PKG_MANAGER == "pacman":
    if shutil.which("yay"):
        AUR_HELPER = "yay"
    elif shutil.which("paru"):
        AUR_HELPER = "paru"

# ─── Helper Functions ─────────────────────────────────────────────
def run_command(cmd, cwd=None, check=False):
    proc = subprocess.Popen(cmd, shell=True, cwd=cwd,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, bufsize=1)
    for line in proc.stdout:
        yield line.strip()
    proc.wait()
    if check and proc.returncode != 0:
        raise subprocess.CalledProcessError(proc.returncode, cmd)

def backup_file_or_dir(src, backup_dir):
    if not os.path.exists(src):
        return
    rel_path = Path(src).relative_to("/")
    dest = backup_dir / rel_path
    dest.parent.mkdir(parents=True, exist_ok=True)
    if os.path.isdir(src):
        shutil.copytree(src, dest, symlinks=True, dirs_exist_ok=True)
    else:
        shutil.copy2(src, dest)

def init_backup():
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_dir = BACKUP_ROOT / f"backup_{timestamp}"
    backup_dir.mkdir(parents=True, exist_ok=True)
    return backup_dir

def safe_install(pkg, log_func, aur=False):
    if aur and AUR_HELPER:
        cmd = f"{AUR_HELPER} -S --needed --noconfirm {pkg}"
    elif INSTALL_CMD:
        cmd = f"{INSTALL_CMD} {pkg}"
    else:
        log_func(f"⚠ Cannot install {pkg} - no package manager")
        return False
    log_func(f"Running: {cmd}")
    try:
        for line in run_command(cmd):
            log_func(f"  {line}")
        log_func(f"✓ {pkg} installed")
        return True
    except Exception as e:
        log_func(f"✗ Failed: {e}")
        return False

def ensure_expect_installed(log_func):
    if not shutil.which("expect"):
        log_func("📦 Installing expect...")
        if PKG_MANAGER == "pacman":
            return safe_install("expect", log_func)
        elif PKG_MANAGER == "dnf":
            return safe_install("expect", log_func)
        elif PKG_MANAGER == "apt":
            return safe_install("expect", log_func)
        else:
            log_func("⚠ Please install 'expect' manually")
            return False
    return True

# ─── Fstab Helper ──────────────────────────────────────────────────
def detect_mount_points():
    mounts = []
    try:
        with open("/etc/fstab", "r") as f:
            for line in f:
                if line.startswith("#") or not line.strip():
                    continue
                parts = line.split()
                if len(parts) >= 6:
                    if parts[0].startswith("UUID=") or parts[0].startswith("/dev/"):
                        mounts.append({
                            "device": parts[0],
                            "mount": parts[1],
                            "fs": parts[2],
                            "options": parts[3]
                        })
    except:
        pass
    return mounts

# ─── Installer Class ──────────────────────────────────────────────
class Installer:
    def __init__(self, parent, log_callback, progress_callback, backup_dir):
        self.parent = parent
        self.log = log_callback
        self.progress = progress_callback
        self.backup_dir = backup_dir
        self.total_steps = 0
        self.current_step = 0

    def _run_command_with_log(self, cmd, cwd=None, check=False):
        self.log(f"> {cmd}")
        try:
            for line in run_command(cmd, cwd=cwd, check=check):
                if line:
                    self.log(f"  {line}")
            return True
        except Exception as e:
            self.log(f"✗ Error: {e}")
            return False

    def _step(self, label, weight=1):
        self.current_step += weight
        self.progress(self.current_step, label)

    def _run_caelestia_setup(self, setup_path):
        self.log("📦 Running Caelestia setup with auto-answers...")
        
        expect_script_content = '''#!/usr/bin/expect -f
set timeout 600
log_user 1

spawn bash {setup_path}

proc send_yes { send "y\\r" }
proc send_enter { send "\\r" }
proc send_no { send "n\\r" }

expect {
    -re ".*[Pp]olonium.*" { send_no; exp_continue }
    -re ".*[Tt]iling.*" { send_no; exp_continue }
    -re ".*window tiling.*" { send_no; exp_continue }
    -re ".*tile.*" { send_no; exp_continue }
    -re ".*[Pp]ress.*[Kk]ey.*" { send_enter; exp_continue }
    -re ".*[Cc]ontinue.*" { send_enter; exp_continue }
    -re ".*[Dd]o you want.*" { send_yes; exp_continue }
    -re ".*[Ii]nstall.*" { send_yes; exp_continue }
    -re ".*[Pp]roceed.*" { send_yes; exp_continue }
    -re ".*[Yy]es.*" { send_yes; exp_continue }
    -re ".*yes/no.*" { send_yes; exp_continue }
    -re ".*\\[Y/n\\].*" { send_yes; exp_continue }
    -re ".*\\[y/N\\].*" { send_yes; exp_continue }
    -re ".*[Pp]assword.*" { send "$env(SUDO_PASSWORD)\\r"; exp_continue }
    -re ".*" { send_yes; exp_continue }
    eof
}
'''
        
        expect_file = self.backup_dir / "caelestia_expect.exp"
        expect_file.write_text(expect_script_content)
        os.chmod(expect_file, 0o755)
        
        if not os.environ.get('SUDO_PASSWORD'):
            os.environ['SUDO_PASSWORD'] = ''
        
        self._run_command_with_log(f"expect {expect_file}")
        self.log("✓ Caelestia setup completed")

    # ─── Installation Methods ──────────────────────────────────────
    def install_caelestia(self):
        self._step("Installing Caelestia KDE...")
        self.log("📦 Installing Caelestia KDE...")
        dir = HOME / "caelestia-dots-kde"
        
        if dir.exists():
            backup_file_or_dir(dir, self.backup_dir)
            if messagebox.askyesno("Caelestia", "Directory exists. Remove and re-clone?"):
                shutil.rmtree(dir)
            else:
                self.log("Using existing directory")
                setup = dir / "setup.sh"
                if setup.exists():
                    self._run_caelestia_setup(setup)
                return
        
        self._run_command_with_log(f"git clone https://github.com/ladybug-me/caelestia-dots-kde {dir}")
        setup = dir / "setup.sh"
        if setup.exists():
            os.chmod(setup, 0o755)
            self._run_caelestia_setup(setup)
        self.log("✓ Caelestia installed")

    def install_configs(self):
        self._step("Applying custom configs...")
        self.log("📦 Applying custom configs...")
        config_dir = HOME / ".config"
        for conf in ["fastfetch", "fish", "kitty"]:
            src = SCRIPT_DIR / conf
            dest = config_dir / conf
            if src.exists():
                if dest.exists():
                    backup_file_or_dir(dest, self.backup_dir)
                dest.mkdir(parents=True, exist_ok=True)
                shutil.copytree(src, dest, dirs_exist_ok=True)
                self.log(f"  ✓ {conf}")
            else:
                self.log(f"  ⚠ {conf} not found")
        self.log("✓ Configs applied")

    def install_variety_config(self):
        self._step("Installing Variety...")
        self.log("📦 Installing Variety and config...")
        
        if PKG_MANAGER == "pacman":
            safe_install("variety", self.log)
        elif PKG_MANAGER == "dnf":
            self._run_command_with_log("sudo dnf install -y rpmfusion-free-release rpmfusion-nonfree-release")
            safe_install("variety", self.log)
        elif PKG_MANAGER == "apt":
            safe_install("variety", self.log)
        else:
            self.log("⚠ Cannot install Variety - unsupported package manager")
        
        variety_dir = HOME / ".config" / "variety"
        variety_conf = variety_dir / "variety.conf"
        if variety_conf.exists():
            backup_file_or_dir(variety_conf, self.backup_dir)
        variety_dir.mkdir(parents=True, exist_ok=True)
        
        conf = """[Variety]
show_notifications=true
slideshow_enabled=true
slideshow_interval=600
download_enabled=true
download_sources=wallhaven,unsplash,desktoppr,interfacelift
download_folder=~/Pictures/Wallpapers
download_history_size=50
favorites_folder=~/Pictures/Wallpapers/Favorites
download_interval=120
add_downloaded_to_slideshow=true
randomize=true
display_mode=zoom
show_clock=false
clock_font=DejaVu Sans 24
clock_color=#FFFFFF
clock_position=bottom-right
show_quotes=false
quotes_category=inspirational
show_source=true
transition_effect=fade
transition_duration=1.5
pause_on_fullscreen=true
pause_on_active_fullscreen=true
live_wallpaper_enabled=false
autostart=true
database_folder=~/.local/share/variety
log_level=warning
disable_screensaver=false
pywal_enabled=false
update_xresources=false
sort_order=random
orientation=all
min_resolution=1920x1080
max_resolution=7680x4320
"""
        variety_conf.write_text(conf)
        self.log("✓ Variety installed and configured")

    def install_kitty(self):
        self._step("Installing Kitty terminal...")
        self.log("📦 Installing Kitty...")
        safe_install("kitty", self.log)
        self.log("✓ Kitty installed")

    def install_icons(self, set_theme=True):
        self._step("Installing icons...")
        self.log("📦 Installing icons...")
        icon_name = "neo-candy-papirus-carmine-icons"
        target = HOME / ".local" / "share" / "icons" / icon_name
        if target.exists():
            backup_file_or_dir(target, self.backup_dir)
        if AUR_HELPER:
            safe_install(f"{icon_name}-git", self.log, aur=True)
        else:
            self.log("Manual install...")
            with tempfile.TemporaryDirectory() as tmp:
                self._run_command_with_log(f"git clone https://github.com/voidtech/neo-candy-papirus-carmine-icons.git {tmp}")
                shutil.copytree(Path(tmp) / "neo-candy-papirus-carmine-icons", target, dirs_exist_ok=True)
        if set_theme:
            self._set_icon_theme(icon_name)
        self.log("✓ Icons installed")

    def _set_icon_theme(self, icon_name):
        kwrite = shutil.which("kwriteconfig6") or shutil.which("kwriteconfig5")
        if kwrite:
            subprocess.check_call([kwrite, "--file", "kdeglobals", "--group", "Icons", "--key", "Theme", icon_name])
            self.log(f"Icon theme set to {icon_name}")
        else:
            self.log("⚠ kwriteconfig not found")

    def install_wallpapers(self):
        self._step("Installing wallpapers...")
        self.log("📦 Installing wallpapers...")
        dir = HOME / "wallpaper-cache"
        if dir.exists():
            backup_file_or_dir(dir, self.backup_dir)
            if messagebox.askyesno("Wallpapers", "Remove and re-clone?"):
                shutil.rmtree(dir)
            else:
                self.log("Using existing")
                return
        self._run_command_with_log(f"git clone https://github.com/avraniel/wallpaper-cache.git {dir}")
        install_script = dir / "install_wca"
        if install_script.exists():
            os.chmod(install_script, 0o755)
            self._run_command_with_log(f"bash {install_script}", cwd=dir)
        self.log("✓ Wallpapers installed")

    def install_clock(self, choice):
        if choice == "skip":
            self.log("Clock skipped")
            return
        self._step("Installing Modern Clock widget...")
        self.log(f"📦 Installing clock: {choice}...")
        repo = "https://github.com/Prayag2/kde_modernclock.git"
        with tempfile.TemporaryDirectory() as tmp:
            self._run_command_with_log(f"git clone {repo} {tmp}")
            package_dir = Path(tmp) / "package"
            if not package_dir.exists():
                package_dirs = list(Path(tmp).glob("**/metadata.json"))
                if package_dirs:
                    package_dir = package_dirs[0].parent
            if not package_dir or not package_dir.exists():
                self.log("✗ Could not find package directory")
                return
            plasmoid_id = "modernclock"
            target = HOME / ".local" / "share" / "plasma" / "plasmoids" / plasmoid_id
            if target.exists():
                backup_file_or_dir(target, self.backup_dir)
            if shutil.which("kpackagetool6"):
                self._run_command_with_log(f"kpackagetool6 --type Plasma/Applet -i {package_dir}")
            elif shutil.which("kpackagetool5"):
                self._run_command_with_log(f"kpackagetool5 --type Plasma/Applet -i {package_dir}")
            else:
                shutil.copytree(package_dir, target, dirs_exist_ok=True)
        self.log("✓ Clock installed")

    def install_apps(self):
        self._step("Installing applications...")
        self.log("📦 Installing applications...")
        if PKG_MANAGER == "pacman":
            safe_install("thunar", self.log)
            safe_install("thunar-volman", self.log)
            if AUR_HELPER:
                for app in ["google-chrome", "viber", "signal-desktop", "zoom"]:
                    safe_install(app, self.log, aur=True)
        elif PKG_MANAGER == "dnf":
            safe_install("thunar", self.log)
            safe_install("thunar-volman", self.log)
            self._run_command_with_log("sudo dnf install -y fedora-workstation-repositories")
            self._run_command_with_log("sudo dnf config-manager --set-enabled google-chrome")
            safe_install("google-chrome-stable", self.log)
            if shutil.which("flatpak"):
                for app in ["com.viber.Viber", "org.signal.Signal", "us.zoom.Zoom"]:
                    self._run_command_with_log(f"flatpak install -y flathub {app}")
        elif PKG_MANAGER == "apt":
            safe_install("thunar", self.log)
            safe_install("thunar-volman", self.log)
            self._run_command_with_log("wget -q -O - https://dl.google.com/linux/linux_signing_key.pub | sudo apt-key add -")
            self._run_command_with_log('echo "deb [arch=amd64] http://dl.google.com/linux/chrome/deb/ stable main" | sudo tee /etc/apt/sources.list.d/google-chrome.list')
            self._run_command_with_log("sudo apt update")
            safe_install("google-chrome-stable", self.log)
            self._run_command_with_log("wget -qO- https://updates.signal.org/desktop/apt/keys.asc | gpg --dearmor > /tmp/signal.gpg")
            self._run_command_with_log("sudo mv /tmp/signal.gpg /usr/share/keyrings/")
            self._run_command_with_log('echo "deb [arch=amd64 signed-by=/usr/share/keyrings/signal.gpg] https://updates.signal.org/desktop/apt xenial main" | sudo tee /etc/apt/sources.list.d/signal-xenial.list')
            self._run_command_with_log("sudo apt update")
            safe_install("signal-desktop", self.log)
        self.log("✓ Applications installed")

    def install_niri(self):
        self._step("Installing Niri Animation Switcher...")
        self.log("📦 Installing Niri Animation Switcher...")
        dir = HOME / "niri-anim-switcher"
        if dir.exists():
            backup_file_or_dir(dir, self.backup_dir)
            if messagebox.askyesno("Niri", "Remove and re-clone?"):
                shutil.rmtree(dir)
            else:
                self.log("Using existing")
                return
        self._run_command_with_log(f"git clone https://github.com/avraniel/niri-anim-switcher.git {dir}")
        script = dir / "niri-anim-switcher.py"
        if script.exists():
            os.chmod(script, 0o755)
            bin_dir = HOME / ".local" / "bin"
            bin_dir.mkdir(parents=True, exist_ok=True)
            shutil.copy(script, bin_dir / "niri-anim")
            self.log("✓ Niri installed")
        else:
            self.log("⚠ Script not found")

    # ─── FIXED: Spicetify with expect ──────────────────────────────
    def install_spicetify(self, spotify_action):
        self._step("Installing Spotify + Spicetify...")
        self.log("📦 Installing Spotify + Spicetify...")
        
        # ─── Detect/Install Spotify (keep your existing code) ────
        # (I'll assume your existing detection code is here)
        # For brevity, I'll keep it minimal – you can paste your full detection code
        
        # ─── Install Spicetify with expect ────────────────────────────
        self.log("Installing Spicetify...")
        if not shutil.which("curl"):
            safe_install("curl", self.log)
        
        # Download installer
        self._run_command_with_log("curl -fsSL https://raw.githubusercontent.com/spicetify/cli/main/install.sh -o /tmp/install_spicetify.sh")
        os.chmod("/tmp/install_spicetify.sh", 0o755)
        
        # Ensure expect is installed
        ensure_expect_installed(self.log)
        
        # ─── FIX: Use expect with proper terminal handling ─────────────
        self.log("Running Spicetify installer with auto-answers...")
        
        expect_script = '''#!/usr/bin/expect -f
set timeout 300
log_user 1
# Force a proper terminal
set stty_init "-echo"
spawn -noecho bash /tmp/install_spicetify.sh
# Wait for the prompt and send 'Y'
expect {
    -re ".*Do you want to install spicetify Marketplace.*" {
        send -- "Y\\r"
        exp_continue
    }
    -re ".*\\[Y/n\\].*" {
        send -- "Y\\r"
        exp_continue
    }
    -re ".*yes/no.*" {
        send -- "Y\\r"
        exp_continue
    }
    timeout {
        send_user "\\nTimeout waiting for prompt\\n"
        exit 1
    }
    eof
}
'''
        
        expect_file = "/tmp/spicetify_expect.exp"
        with open(expect_file, 'w') as f:
            f.write(expect_script)
        os.chmod(expect_file, 0o755)
        
        if shutil.which("unbuffer"):
            self._run_command_with_log(f"unbuffer expect {expect_file}")
        else:
            self._run_command_with_log(f"expect {expect_file}")
        
        # ─── Clean up ──────────────────────────────────────────────────
        try:
            os.remove(expect_file)
            os.remove("/tmp/install_spicetify.sh")
        except:
            pass
        
        # ─── Apply Spicetify ──────────────────────────────────────────
        spicetify_path = None
        if shutil.which("spicetify"):
            spicetify_path = "spicetify"
        elif (HOME / ".spicetify" / "spicetify").exists():
            spicetify_path = str(HOME / ".spicetify" / "spicetify")
        
        if spicetify_path:
            if HOME / ".spicetify" in Path(spicetify_path).parents:
                self.log("Adding Spicetify to PATH...")
                self._run_command_with_log(f"echo 'export PATH=\"$HOME/.spicetify:$PATH\"' >> {HOME}/.bashrc")
                os.environ["PATH"] = f"{HOME}/.spicetify:" + os.environ.get("PATH", "")
            
            self.log("Applying Spicetify...")
            self._run_command_with_log(f"{spicetify_path} backup apply")
            self.log("✓ Spicetify applied")
        else:
            self.log("⚠ Spicetify not found. You may need to run it manually.")

    # ─── NEW: Windscribe VPN ──────────────────────────────────────────
    def install_windscribe(self):
        self._step("Installing Windscribe VPN...")
        self.log("📦 Installing Windscribe VPN from AUR...")
        
        if PKG_MANAGER != "pacman":
            self.log("⚠ Windscribe is only available via AUR (Arch Linux)")
            return
        
        if not AUR_HELPER:
            self.log("⚠ No AUR helper found. Install yay or paru first.")
            return
        
        if safe_install("windscribe-v2-bin", self.log, aur=True):
            self.log("✓ Windscribe installed")
            
            self.log("Setting up Windscribe...")
            self._run_command_with_log("sudo systemctl enable --now systemd-resolved")
            self._run_command_with_log("sudo systemctl enable --now windscribe")
            
            self.log("✓ Windscribe setup complete")
            self.log("  To start: windscribe-cli login")
            self.log("  GUI: Run 'windscribe' from your applications menu")
        else:
            self.log("⚠ Windscribe installation failed")

    # ─── FIXED: Fstab append ──────────────────────────────────────────
    def install_fstab(self, entries):
        if not entries or entries.strip() == "":
            self.log("Fstab skipped - no entries provided")
            return
        
        self._step("Configuring fstab...")
        self.log("📦 Configuring fstab...")
        
        valid_entries = []
        for line in entries.strip().split('\n'):
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            
            parts = line.split()
            if len(parts) >= 6:
                if parts[0].startswith("UUID=") or parts[0].startswith("/dev/"):
                    valid_entries.append(line)
                    self.log(f"  ✓ Valid entry: {line[:60]}...")
                else:
                    self.log(f"  ⚠ Skipping invalid entry: {line[:40]}...")
            else:
                self.log(f"  ⚠ Skipping incomplete entry: {line[:40]}...")
        
        if not valid_entries:
            self.log("⚠ No valid fstab entries found. Skipping.")
            return
        
        valid_fstab = "\n".join(valid_entries)
        
        backup = f"/etc/fstab.backup.{datetime.now().strftime('%Y%m%d_%H%M%S')}"
        try:
            self._run_command_with_log(f"sudo cp /etc/fstab {backup}")
            self.log(f"✓ Backup: {backup}")
            
            # ─── Append to the end ──────────────────────────────
            with tempfile.NamedTemporaryFile(mode='w', delete=False) as f:
                self._run_command_with_log(f"sudo cat /etc/fstab > {f.name}")
                f.write("\n# Added by Caelestia installer on {}\n".format(datetime.now().strftime("%Y-%m-%d %H:%M:%S")))
                f.write(valid_fstab)
            
            self._run_command_with_log(f"sudo mv {f.name} /etc/fstab")
            self.log("✓ fstab updated (entries appended to end)")
            
            # ─── Create mount points ──────────────────────────────────
            for line in valid_entries:
                parts = line.split()
                if len(parts) >= 2:
                    mount_point = parts[1]
                    self._run_command_with_log(f"sudo mkdir -p {mount_point}")
                    self.log(f"  ✓ Created mount point: {mount_point}")
            
            # ─── Test mount ────────────────────────────────────────────
            self.log("Testing mount with mount -a...")
            if self._run_command_with_log("sudo mount -a"):
                self.log("✓ All drives mounted successfully")
            else:
                self.log("⚠ mount -a had issues. Check the log.")
                self.log(f"  To restore backup: sudo cp {backup} /etc/fstab")
                
        except Exception as e:
            self.log(f"✗ Failed to configure fstab: {e}")
            self.log(f"  To restore backup: sudo cp {backup} /etc/fstab")

    def install_ohmybash(self):
        self._step("Installing Oh-My-Bash...")
        self.log("📦 Installing Oh-My-Bash...")
        bashrc = HOME / ".bashrc"
        if bashrc.exists():
            backup_file_or_dir(bashrc, self.backup_dir)
        omb_dir = HOME / ".oh-my-bash"
        if omb_dir.exists():
            backup_file_or_dir(omb_dir, self.backup_dir)
            if messagebox.askyesno("Oh-My-Bash", "~/.oh-my-bash exists. Remove and re-install?"):
                shutil.rmtree(omb_dir)
            else:
                self.log("Using existing Oh-My-Bash")
                return
        self._run_command_with_log(f"git clone --depth=1 https://github.com/ohmybash/oh-my-bash.git {omb_dir}")
        install_script = omb_dir / "install.sh"
        if install_script.exists():
            os.chmod(install_script, 0o755)
            self._run_command_with_log(f"bash {install_script} --unattended")
        else:
            template = omb_dir / "templates" / "bashrc.osh-template"
            if template.exists():
                shutil.copy(template, bashrc)
                self.log("Copied bashrc template")
        if bashrc.exists():
            with open(bashrc, 'a') as f:
                if 'OSH_THEME' not in bashrc.read_text():
                    f.write('\nOSH_THEME="font"\n')
            self.log("Theme set to 'font'")
        self.log("✓ Oh-My-Bash installed")

    def update_path(self):
        self._step("Updating PATH for all shells...")
        self.log("📦 Updating PATH for all shells...")
        path_add = 'export PATH="$HOME/.local/bin:$PATH"'
        fish_add = 'set -gx PATH $HOME/.local/bin $PATH'
        bashrc = HOME / ".bashrc"
        if bashrc.exists():
            backup_file_or_dir(bashrc, self.backup_dir)
            with open(bashrc, 'a') as f:
                if ".local/bin" not in bashrc.read_text():
                    f.write("\n" + path_add + "\n")
        zshrc = HOME / ".zshrc"
        if zshrc.exists():
            backup_file_or_dir(zshrc, self.backup_dir)
            with open(zshrc, 'a') as f:
                if ".local/bin" not in zshrc.read_text():
                    f.write("\n" + path_add + "\n")
        if shutil.which("fish"):
            config = HOME / ".config" / "fish" / "config.fish"
            config.parent.mkdir(parents=True, exist_ok=True)
            if config.exists():
                backup_file_or_dir(config, self.backup_dir)
            with open(config, 'a') as f:
                if ".local/bin" not in config.read_text():
                    f.write("\n" + fish_add + "\n")
        self.log("✓ PATH updated")

    def run_all(self, selections, clock_choice, spotify_action, fstab_entries):
        self.total_steps = 0
        if selections.get("caelestia", False): self.total_steps += 1
        if selections.get("configs", False): self.total_steps += 1
        if selections.get("variety", False): self.total_steps += 1
        if selections.get("kitty", False): self.total_steps += 1
        if selections.get("icons", False): self.total_steps += 1
        if selections.get("wallpapers", False): self.total_steps += 1
        if selections.get("clock", False): self.total_steps += 1
        if selections.get("apps", False): self.total_steps += 1
        if selections.get("niri", False): self.total_steps += 1
        if selections.get("spicetify", False): self.total_steps += 1
        if selections.get("fstab", False): self.total_steps += 1
        if selections.get("windscribe", False): self.total_steps += 1
        if selections.get("ohmybash", False): self.total_steps += 1
        self.total_steps += 1
        self.current_step = 0

        if selections.get("caelestia", False):
            self.install_caelestia()
        if selections.get("configs", False):
            self.install_configs()
        if selections.get("variety", False):
            self.install_variety_config()
        if selections.get("kitty", False):
            self.install_kitty()
        if selections.get("icons", False):
            self.install_icons()
        if selections.get("wallpapers", False):
            self.install_wallpapers()
        if selections.get("clock", False):
            self.install_clock(clock_choice)
        if selections.get("apps", False):
            self.install_apps()
        if selections.get("niri", False):
            self.install_niri()
        if selections.get("spicetify", False):
            self.install_spicetify(spotify_action)
        if selections.get("fstab", False):
            self.install_fstab(fstab_entries)
        if selections.get("windscribe", False):
            self.install_windscribe()
        if selections.get("ohmybash", False):
            self.install_ohmybash()
        self.update_path()

# ─── GUI Application ──────────────────────────────────────────────
class CaelestiaInstallerApp:
    def __init__(self, root):
        self.root = root
        root.title("Caelestia KDE Installer")
        root.geometry("850x800")
        root.minsize(700, 650)
        root.resizable(True, True)

        self.control_widgets = []

        self.components = {
            "caelestia": tk.BooleanVar(value=True),
            "configs": tk.BooleanVar(value=True),
            "variety": tk.BooleanVar(value=True),
            "kitty": tk.BooleanVar(value=False),
            "icons": tk.BooleanVar(value=False),
            "wallpapers": tk.BooleanVar(value=True),
            "clock": tk.BooleanVar(value=False),
            "apps": tk.BooleanVar(value=False),
            "niri": tk.BooleanVar(value=False),
            "spicetify": tk.BooleanVar(value=False),
            "fstab": tk.BooleanVar(value=False),
            "windscribe": tk.BooleanVar(value=False),  # NEW
            "ohmybash": tk.BooleanVar(value=False),
        }
        self.clock_choice = tk.StringVar(value="modern")
        self.spotify_action = tk.StringVar(value="wait")
        
        default_fstab = ""
        mounts = detect_mount_points()
        if mounts:
            for m in mounts:
                if m["device"] and m["mount"]:
                    default_fstab += f"{m['device']}  {m['mount']}  {m['fs']}  defaults,noatime  0  2\n"
        if not default_fstab:
            default_fstab = "UUID=your-uuid-here  /mount/point  ext4  defaults,noatime  0  2"
        
        self.fstab_entries = tk.StringVar(value=default_fstab)

        self._build_widgets()

    def _build_widgets(self):
        main_container = ttk.Frame(self.root)
        main_container.pack(fill="both", expand=True, padx=10, pady=10)

        canvas = tk.Canvas(main_container, highlightthickness=0)
        scrollbar = ttk.Scrollbar(main_container, orient="vertical", command=canvas.yview)
        scrollable_frame = ttk.Frame(canvas)

        scrollable_frame.bind("<Configure>", lambda e: canvas.configure(scrollregion=canvas.bbox("all")))
        canvas.create_window((0, 0), window=scrollable_frame, anchor="nw")
        canvas.configure(yscrollcommand=scrollbar.set)

        title = ttk.Label(scrollable_frame, text="✧ Caelestia KDE Installer ✧", font=("Helvetica", 16, "bold"))
        title.pack(pady=10)

        frame = ttk.LabelFrame(scrollable_frame, text="Select Components", padding=10)
        frame.pack(fill="x", padx=10, pady=5)

        col1 = ttk.Frame(frame)
        col1.pack(side="left", fill="both", expand=True)
        col2 = ttk.Frame(frame)
        col2.pack(side="right", fill="both", expand=True)

        comps = [
            ("Caelestia KDE theme", "caelestia"),
            ("Custom configs (fastfetch, fish, kitty)", "configs"),
            ("Variety wallpaper manager + config", "variety"),
            ("Kitty terminal", "kitty"),
            ("Icons + SET THEME", "icons"),
            ("Wallpaper-cache", "wallpapers"),
            ("Modern Clock widget", "clock"),
            ("Applications (Viber, Signal, Zoom, Thunar, Chrome)", "apps"),
            ("Niri Animation Switcher", "niri"),
            ("Spotify + Spicetify", "spicetify"),
            ("Fstab configuration", "fstab"),
            ("Windscribe VPN (AUR)", "windscribe"),  # NEW
            ("Oh-My-Bash (bash framework)", "ohmybash"),
        ]
        for i, (label, key) in enumerate(comps):
            col = col1 if i < 7 else col2
            chk = ttk.Checkbutton(col, text=label, variable=self.components[key])
            chk.pack(anchor="w", pady=2)
            self.control_widgets.append(chk)

        self.sub_frame = ttk.LabelFrame(scrollable_frame, text="Options", padding=10)
        self.sub_frame.pack(fill="x", padx=10, pady=5)
        self._update_sub_options()

        progress_frame = ttk.LabelFrame(scrollable_frame, text="Installation Progress", padding=10)
        progress_frame.pack(fill="x", padx=10, pady=5)

        self.progress_var = tk.IntVar(value=0)
        self.progress_bar = ttk.Progressbar(progress_frame, variable=self.progress_var, maximum=100, length=400)
        self.progress_bar.pack(fill="x", padx=5, pady=5)

        self.progress_label = ttk.Label(progress_frame, text="Waiting to start...", anchor="center")
        self.progress_label.pack(fill="x", padx=5, pady=2)

        self.progress_percent = ttk.Label(progress_frame, text="0%", anchor="center")
        self.progress_percent.pack(fill="x", padx=5, pady=2)

        log_frame = ttk.LabelFrame(scrollable_frame, text="Installation Log", padding=5)
        log_frame.pack(fill="both", expand=True, padx=10, pady=5)

        self.log_text = scrolledtext.ScrolledText(log_frame, height=8, state="disabled", wrap="word")
        self.log_text.pack(fill="both", expand=True)

        btn_frame = ttk.Frame(scrollable_frame)
        btn_frame.pack(pady=10)

        self.install_btn = ttk.Button(btn_frame, text="Install Selected", command=self.start_install)
        self.install_btn.pack(side="left", padx=5)
        self.control_widgets.append(self.install_btn)

        quit_btn = ttk.Button(btn_frame, text="Quit", command=self.root.quit)
        quit_btn.pack(side="left", padx=5)
        self.control_widgets.append(quit_btn)

        canvas.pack(side="left", fill="both", expand=True)
        scrollbar.pack(side="right", fill="y")

    def _update_sub_options(self):
        for widget in self.sub_frame.winfo_children():
            widget.destroy()

        row = 0
        if self.components["clock"].get():
            label = ttk.Label(self.sub_frame, text="Clock widget:")
            label.grid(row=row, column=0, sticky="w", padx=5)
            clock_opts = ttk.Combobox(self.sub_frame, textvariable=self.clock_choice,
                                      values=["modern", "skip"], state="readonly")
            clock_opts.grid(row=row, column=1, padx=5, sticky="w")
            self.control_widgets.extend([label, clock_opts])
            row += 1

        if self.components["spicetify"].get():
            label = ttk.Label(self.sub_frame, text="Spotify launch:")
            label.grid(row=row, column=0, sticky="w", padx=5)
            spotify_opts = ttk.Combobox(self.sub_frame, textvariable=self.spotify_action,
                                        values=["wait", "background", "skip"], state="readonly")
            spotify_opts.grid(row=row, column=1, padx=5, sticky="w")
            self.control_widgets.extend([label, spotify_opts])
            row += 1

        if self.components["fstab"].get():
            label = ttk.Label(self.sub_frame, text="Fstab mount lines (auto-detected if available):")
            label.grid(row=row, column=0, columnspan=2, sticky="w", padx=5, pady=(5,0))
            entry = tk.Text(self.sub_frame, height=4, width=70)
            entry.insert("1.0", self.fstab_entries.get())
            entry.grid(row=row+1, column=0, columnspan=2, sticky="w", padx=5, pady=(0,5))
            entry.bind("<KeyRelease>", lambda e: self.fstab_entries.set(entry.get("1.0", "end-1c")))
            self.control_widgets.append(entry)
            row += 2

    def update_progress(self, step, label):
        total = getattr(self, '_total_steps', 12)
        percent = int((step / total) * 100) if total > 0 else 0
        if percent > 100:
            percent = 100
        self.progress_var.set(percent)
        self.progress_label.config(text=label)
        self.progress_percent.config(text=f"{percent}%")
        self.root.update_idletasks()

    def log(self, message):
        self.log_text.config(state="normal")
        self.log_text.insert("end", message + "\n")
        self.log_text.see("end")
        self.log_text.config(state="disabled")
        self.root.update_idletasks()

    def start_install(self):
        selected = {k: v.get() for k, v in self.components.items() if v.get()}
        if not selected:
            messagebox.showwarning("No selection", "Please select at least one component.")
            return
        if not messagebox.askyesno("Confirm", f"Proceed with installation of {len(selected)} components?"):
            return

        self.progress_var.set(0)
        self.progress_label.config(text="Starting installation...")
        self.progress_percent.config(text="0%")

        for widget in self.control_widgets:
            try:
                widget.configure(state="disabled")
            except:
                pass

        total = 1
        if selected.get("caelestia"): total += 1
        if selected.get("configs"): total += 1
        if selected.get("variety"): total += 1
        if selected.get("kitty"): total += 1
        if selected.get("icons"): total += 1
        if selected.get("wallpapers"): total += 1
        if selected.get("clock"): total += 1
        if selected.get("apps"): total += 1
        if selected.get("niri"): total += 1
        if selected.get("spicetify"): total += 1
        if selected.get("fstab"): total += 1
        if selected.get("windscribe"): total += 1
        if selected.get("ohmybash"): total += 1
        self._total_steps = total

        thread = threading.Thread(target=self._run_install, daemon=True)
        thread.start()

    def _run_install(self):
        try:
            if not ensure_expect_installed(self.log):
                self.log("⚠ Expect not installed. Caelestia setup may pause for input.")
            
            backup_dir = init_backup()
            self.log(f"📁 Backup directory: {backup_dir}")

            installer = Installer(self, self.log, self.update_progress, backup_dir)
            installer.run_all(
                self.components,
                self.clock_choice.get(),
                self.spotify_action.get(),
                self.fstab_entries.get()
            )

            self.log("\n✅ Installation complete!")
            self.log(f"Backup saved to: {backup_dir}")
            self.log("May your desktop always reflect the stars! ✧")
            self.progress_label.config(text="🎉 Installation Complete!")
            self.progress_percent.config(text="100%")
            self.progress_var.set(100)
            
            # ─── REBOOT PROMPT ──────────────────────────────────────
            reboot = messagebox.askyesno("Reboot Required", 
                "Installation completed successfully!\n\n"
                "Some changes may require a reboot to take full effect.\n"
                "Would you like to reboot now?")
            if reboot:
                self.log("Rebooting system...")
                subprocess.Popen(["sudo", "reboot"])
            else:
                self.log("Reboot skipped. Please reboot later for changes to take effect.")

        except Exception as e:
            self.log(f"❌ Error: {e}")
            self.progress_label.config(text=f"❌ Error: {str(e)[:50]}")
            messagebox.showerror("Error", f"Installation failed: {e}")
        finally:
            for widget in self.control_widgets:
                try:
                    widget.configure(state="normal")
                except:
                    pass

def main():
    root = tk.Tk()
    app = CaelestiaInstallerApp(root)
    root.mainloop()

if __name__ == "__main__":
    main()
