# 12-kali.justfile - Kali tools in rootless podman (immutablue-kali)

IMMUTABLUE_KALI := "immutablue-kali"


# Kali tiers and whether each image is built
[group('kali')]
kali_tiers:
    {{ IMMUTABLUE_KALI }} tiers

# Create a Kali instance (tier: essentials, standard, full, everything)
[group('kali')]
kali_create name tier="essentials":
    {{ IMMUTABLUE_KALI }} create "{{ name }}" --tier "{{ tier }}"

# List Kali instances
[group('kali')]
kali_list:
    {{ IMMUTABLUE_KALI }} list

# Open a shell in a Kali instance
[group('kali')]
kali_shell name:
    {{ IMMUTABLUE_KALI }} shell "{{ name }}"

# Delete a Kali instance, keeping its workspace
[group('kali')]
kali_remove name:
    {{ IMMUTABLUE_KALI }} remove "{{ name }}"
