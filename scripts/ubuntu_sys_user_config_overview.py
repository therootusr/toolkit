import subprocess
import os

def run_command(command):
    """Executes a command and returns its output, handling errors."""
    try:
        process = subprocess.run(
            command,
            shell=True,
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        return process.stdout.strip()
    except subprocess.CalledProcessError as e:
        return f"Error executing command: {command}\n{e.stderr.strip()}"

print("--- VDI Security Audit ---")
print("This script is running in read-only mode and will not change any configuration.\n")

# --- 1. User and Group Analysis ---
print("="*20)
print("1. User and Group Analysis")
print("="*20)
print("\n[+] Non-system users (UID >= 1000):")
print(run_command("awk -F: '$3 >= 1000 && $1 != \"nobody\" {print $1}' /etc/passwd"))

print("\n[+] All users including network users (from SSSD etc.):")
print(run_command("getent passwd | awk -F: '$3 >= 1000 && $1 != \"nobody\" {print $1}'"))


print("\n[+] Members of the 'sudo' group:")
print(run_command("getent group sudo"))

# --- 2. Central Management Detection (SSSD/LDAP) ---
print("\n" + "="*20)
print("2. Central Management (SSSD)")
print("="*20)
print("\n[+] Checking for SSSD configuration file...")
if os.path.exists("/etc/sssd/sssd.conf"):
    print("SSSD configuration found at /etc/sssd/sssd.conf. This machine is likely centrally managed.")
    print(run_command("cat /etc/sssd/sssd.conf"))
else:
    print("No SSSD configuration file found.")

print("\n[+] Checking SSSD service status:")
print(run_command("systemctl status sssd"))


# --- 3. SSH Access Configuration ---
print("\n" + "="*20)
print("3. SSH Access Configuration")
print("="*20)
print("\n[+] SSHd config (/etc/ssh/sshd_config):")
print(run_command("grep -E '^(PermitRootLogin|PasswordAuthentication|AllowUsers|AllowGroups|ChallengeResponseAuthentication)' /etc/ssh/sshd_config"))


# --- 4. Network Listeners ---
print("\n" + "="*20)
print("4. Active Network Listeners")
print("="*20)
print("\n[+] Showing services listening for connections (TCP/UDP):")
print(run_command("ss -tulnp"))


# --- 5. Scheduled Tasks ---
print("\n" + "="*20)
print("5. Scheduled Tasks (Cron & Systemd Timers)")
print("="*20)
print("\n[+] Root's crontab:")
print(run_command("crontab -l -u root"))
print("\n[+] System-wide crontabs (/etc/cron.*):")
cron_dirs = "/etc/crontab /etc/cron.d/ /etc/cron.hourly/ /etc/cron.daily/ /etc/cron.weekly/ /etc/cron.monthly/"
print(run_command(f"grep -r . {cron_dirs} 2>/dev/null"))

print("\n[+] Active Systemd Timers:")
print(run_command("systemctl list-timers --all"))


# --- 6. Privilege Escalation Rules ---
print("\n" + "="*20)
print("6. Privilege Escalation Rules (sudoers/polkit)")
print("="*20)
print("\n[+] Sudo rules granting NOPASSWD or ALL:")
print(run_command("grep -rE 'NOPASSWD|ALL' /etc/sudoers /etc/sudoers.d/"))
print("\n[+] Polkit local authority rules:")
print(run_command("ls /etc/polkit-1/localauthority/"))


print("\n--- End of Audit ---")
