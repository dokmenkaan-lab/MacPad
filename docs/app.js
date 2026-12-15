(function () {
  "use strict";

  const APPLE_SMC_KEY = "ourhardworkbythesewordsguardedpleasedontsteal(c)AppleComputerInc";

  const PRESETS = {
    a16: {
      shortName: "iPad (A16)",
      displayName: "iPad (A16, 11th Gen) — 6 GB RAM",
      totalRAMGB: 6,
      safeVMRAMCeilingMB: 3584,
      recommendedVCPUs: 2,
      defaultDisplayResolution: "1280x800",
      enableSound: false
    },
    m1_8gb: {
      shortName: "iPad M1 (8 GB)",
      displayName: "iPad Air / Pro (M1) — 8 GB RAM",
      totalRAMGB: 8,
      safeVMRAMCeilingMB: 4608,
      recommendedVCPUs: 4,
      defaultDisplayResolution: "1440x900",
      enableSound: true
    },
    m1_16gb: {
      shortName: "iPad M1 (16 GB)",
      displayName: "iPad Pro (M1, 1–2 TB) — 16 GB RAM",
      totalRAMGB: 16,
      safeVMRAMCeilingMB: 8192,
      recommendedVCPUs: 4,
      defaultDisplayResolution: "1600x1000",
      enableSound: true
    },
    m2_8gb: {
      shortName: "iPad M2 (8 GB)",
      displayName: "iPad Air / Pro (M2) — 8 GB RAM",
      totalRAMGB: 8,
      safeVMRAMCeilingMB: 4608,
      recommendedVCPUs: 4,
      defaultDisplayResolution: "1440x900",
      enableSound: true
    },
    m2_16gb: {
      shortName: "iPad M2 (16 GB)",
      displayName: "iPad Pro (M2, 1–2 TB) — 16 GB RAM",
      totalRAMGB: 16,
      safeVMRAMCeilingMB: 8192,
      recommendedVCPUs: 4,
      defaultDisplayResolution: "1600x1000",
      enableSound: true
    },
    m3_8gb: {
      shortName: "iPad M3 (8 GB)",
      displayName: "iPad Air (M3) — 8 GB RAM",
      totalRAMGB: 8,
      safeVMRAMCeilingMB: 4608,
      recommendedVCPUs: 4,
      defaultDisplayResolution: "1440x900",
      enableSound: true
    },
    m4_8gb: {
      shortName: "iPad M4 (8 GB)",
      displayName: "iPad Air / Pro (M4) — 8 GB RAM",
      totalRAMGB: 8,
      safeVMRAMCeilingMB: 4608,
      recommendedVCPUs: 4,
      defaultDisplayResolution: "1440x900",
      enableSound: true
    },
    m4_16gb: {
      shortName: "iPad M4 (16 GB)",
      displayName: "iPad Pro (M4, 1–2 TB) — 16 GB RAM",
      totalRAMGB: 16,
      safeVMRAMCeilingMB: 8192,
      recommendedVCPUs: 4,
      defaultDisplayResolution: "1600x1000",
      enableSound: true
    },
    m5_12gb: {
      shortName: "iPad M5 (12 GB)",
      displayName: "iPad Pro (M5, 256/512 GB) — 12 GB RAM",
      totalRAMGB: 12,
      safeVMRAMCeilingMB: 7168,
      recommendedVCPUs: 4,
      defaultDisplayResolution: "1600x1000",
      enableSound: true
    },
    m5_16gb: {
      shortName: "iPad M5 (16 GB)",
      displayName: "iPad Pro (M5, 1–2 TB) — 16 GB RAM",
      totalRAMGB: 16,
      safeVMRAMCeilingMB: 8192,
      recommendedVCPUs: 4,
      defaultDisplayResolution: "1600x1000",
      enableSound: true
    }
  };

  const RELEASES = {
    catalina: {
      title: "macOS Catalina (10.15)",
      supported: true,
      boardID: "Mac-00BE6ED71E35EB86",
      idealRAMMB: 4096,
      recommendedDiskGB: 48,
      nicHardware: "e1000-82545em",
      openCore: "KVM-OpenCore v21",
      cpuFlags: "Penryn,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+aes",
      note: "Lightest 64-bit Intel macOS. Best everyday responsiveness on 6 GB iPad (A16)."
    },
    bigSur: {
      title: "macOS Big Sur (11)",
      supported: true,
      boardID: "Mac-2BD1B31983FE1663",
      idealRAMMB: 4096,
      recommendedDiskGB: 48,
      nicHardware: "vmxnet3",
      openCore: "OSX-KVM OpenCore",
      cpuFlags: "Penryn,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+aes",
      note: "Modern UI redesign with reliable Penryn QEMU TCG execution across A16 and M1–M5."
    },
    monterey: {
      title: "macOS Monterey (12)",
      supported: true,
      boardID: "Mac-E43C1C25D4880AD6",
      idealRAMMB: 4096,
      recommendedDiskGB: 64,
      nicHardware: "vmxnet3",
      openCore: "OSX-KVM OpenCore",
      cpuFlags: "Penryn,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+aes",
      note: "Recommended sweet spot for iPad (A16): modern app compatibility without AVX2 overhead."
    },
    ventura: {
      title: "macOS Ventura (13)",
      supported: true,
      boardID: "Mac-B4831CEBD52A0C4C",
      idealRAMMB: 6144,
      recommendedDiskGB: 64,
      nicHardware: "vmxnet3",
      openCore: "OSX-KVM OpenCore",
      cpuFlags: "Haswell-noTSX,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+avx,+avx2,+aes,+fma,+bmi1,+bmi2",
      note: "Requires Haswell-noTSX AVX2 emulation; runs comfortably on 8 GB+ M-series and fits A16 at 3.5 GB."
    },
    sonoma: {
      title: "macOS Sonoma (14)",
      supported: true,
      boardID: "Mac-827FAC58A8FDFA22",
      idealRAMMB: 6144,
      recommendedDiskGB: 64,
      nicHardware: "vmxnet3",
      openCore: "OSX-KVM OpenCore",
      cpuFlags: "Haswell-noTSX,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+avx,+avx2,+aes,+fma,+bmi1,+bmi2",
      note: "Uses Haswell-noTSX flags; benefits from 6+ GB VM allocation on M1–M5 (12–16 GB) iPads."
    },
    sequoia: {
      title: "macOS Sequoia (15)",
      supported: true,
      boardID: "Mac-7BA5B2D9E42DDD94",
      idealRAMMB: 8192,
      recommendedDiskGB: 80,
      nicHardware: "vmxnet3",
      openCore: "OSX-KVM OpenCore",
      cpuFlags: "Skylake-Client,-hle,-rtm,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+avx,+avx2,+aes,+fma,+bmi1,+bmi2,+xsave,+xsaveopt,check",
      note: "Heavy workload on 6 GB iPad (A16); recommended on 12–16 GB M-series iPads."
    },
    tahoe: {
      title: "macOS Tahoe (26)",
      supported: true,
      boardID: "Mac-CFF7D910A743CAAF",
      idealRAMMB: 8192,
      recommendedDiskGB: 80,
      nicHardware: "vmxnet3",
      openCore: "OSX-KVM OpenCore",
      cpuFlags: "Skylake-Client,-hle,-rtm,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+avx,+avx2,+aes,+fma,+bmi1,+bmi2,+xsave,+xsaveopt,check",
      note: "Final x86_64 macOS release. Includes USB EHCI keyboard compatibility flag for installer GUI."
    },
    goldenGate: {
      title: "macOS Golden Gate (27)",
      supported: false,
      boardID: "—",
      idealRAMMB: 8192,
      recommendedDiskGB: 80,
      nicHardware: "—",
      openCore: "Apple Silicon Only",
      cpuFlags: "",
      note: ""
    }
  };

  function computeCompatibility(releaseKey, presetKey) {
    if (releaseKey === "goldenGate") {
      return { cls: "tier-unsupported", label: "Unsupported (Apple Silicon Only)" };
    }
    if (presetKey === "a16") {
      if (releaseKey === "catalina" || releaseKey === "bigSur" || releaseKey === "monterey") {
        return { cls: "tier-optimal", label: "Recommended" };
      }
      if (releaseKey === "ventura" || releaseKey === "sonoma") {
        return { cls: "tier-playable", label: "Supported" };
      }
      return { cls: "tier-heavy", label: "Heavy (Tight RAM)" };
    }
    if (presetKey === "m1_8gb" || presetKey === "m2_8gb" || presetKey === "m3_8gb" || presetKey === "m4_8gb") {
      if (releaseKey === "catalina" || releaseKey === "bigSur" || releaseKey === "monterey" || releaseKey === "ventura") {
        return { cls: "tier-optimal", label: "Recommended" };
      }
      return { cls: "tier-playable", label: "Supported" };
    }
    return { cls: "tier-optimal", label: "Recommended" };
  }

  function recommendSpecs(releaseKey, presetKey) {
    const preset = PRESETS[presetKey];
    const release = RELEASES[releaseKey];
    const ceilingMB = preset.safeVMRAMCeilingMB;

    let ramMB;
    if (presetKey === "a16") {
      ramMB = (releaseKey === "catalina" || releaseKey === "bigSur" || releaseKey === "monterey") ? 3072 : 3584;
    } else if (presetKey === "m1_8gb" || presetKey === "m2_8gb" || presetKey === "m3_8gb" || presetKey === "m4_8gb") {
      ramMB = Math.min(ceilingMB, release.idealRAMMB === 8192 ? 4608 : 4096);
    } else if (presetKey === "m5_12gb") {
      ramMB = Math.min(ceilingMB, release.idealRAMMB >= 6144 ? 6144 : 4096);
    } else {
      ramMB = Math.min(ceilingMB, release.idealRAMMB);
    }

    let vcpus;
    if (presetKey === "a16") {
      vcpus = 2;
    } else if (releaseKey === "sequoia" || releaseKey === "tahoe") {
      vcpus = preset.totalRAMGB >= 12 ? 6 : 4;
    } else {
      vcpus = preset.recommendedVCPUs;
    }

    const diskGB = (presetKey === "a16" && release.recommendedDiskGB > 64)
      ? 64
      : release.recommendedDiskGB;

    const qemuArgs = [
      "-device", `isa-applesmc,osk=${APPLE_SMC_KEY}`,
      "-smbios", "type=2",
      "-global", "ICH9-LPC.acpi-pci-hotplug-with-bridge-support=off",
      "-global", "nec-usb-xhci.msi=off",
      "-cpu", release.cpuFlags
    ];

    if (releaseKey === "sequoia" || releaseKey === "tahoe") {
      qemuArgs.push("-device", "usb-kbd,bus=ehci.0,port=2");
    }

    return {
      preset,
      release,
      tier: computeCompatibility(releaseKey, presetKey),
      ramMB,
      ceilingMB,
      vcpus,
      diskGB,
      qemuArgsText: qemuArgs.join(" ")
    };
  }

  const ipadSelect = document.getElementById("ipad-select");
  const macosSelect = document.getElementById("macos-select");
  const specTitle = document.getElementById("spec-title");
  const specTierBadge = document.getElementById("spec-tier-badge");
  const specGrid = document.getElementById("spec-grid");
  const specRam = document.getElementById("spec-ram");
  const specVcpus = document.getElementById("spec-vcpus");
  const specDisk = document.getElementById("spec-disk");
  const specDisplay = document.getElementById("spec-display");
  const specOpencore = document.getElementById("spec-opencore");
  const specBoard = document.getElementById("spec-board");
  const qemuBlockWrap = document.getElementById("qemu-block-wrap");
  const qemuArgsEl = document.getElementById("qemu-args");
  const goldenGateCallout = document.getElementById("golden-gate-callout");
  const specNote = document.getElementById("spec-note");
  const copyQemuBtn = document.getElementById("copy-qemu-btn");
  const copyBuildBtn = document.getElementById("copy-build-btn");
  const buildCmdEl = document.getElementById("build-cmd");

  function renderSpecCalculator() {
    if (!ipadSelect || !macosSelect) return;
    const presetKey = ipadSelect.value;
    const releaseKey = macosSelect.value;
    const result = recommendSpecs(releaseKey, presetKey);

    specTitle.textContent = `${result.release.title} on ${result.preset.shortName}`;
    specTierBadge.textContent = result.tier.label;
    specTierBadge.className = `tier-tag ${result.tier.cls}`;

    if (!result.release.supported) {
      specGrid.classList.add("hidden");
      qemuBlockWrap.classList.add("hidden");
      specNote.classList.add("hidden");
      goldenGateCallout.classList.remove("hidden");
      return;
    }

    specGrid.classList.remove("hidden");
    qemuBlockWrap.classList.remove("hidden");
    specNote.classList.remove("hidden");
    goldenGateCallout.classList.add("hidden");

    specRam.textContent = `${result.ramMB} MB (max ${result.ceilingMB} MB)`;
    specVcpus.textContent = `${result.vcpus} vCPUs`;
    specDisk.textContent = `${result.diskGB} GB sparse`;
    specDisplay.textContent = `${result.preset.defaultDisplayResolution} (${result.preset.enableSound ? "Audio On" : "Audio Off"})`;
    specOpencore.textContent = `${result.release.openCore} / ${result.release.nicHardware}`;
    specBoard.textContent = result.release.boardID;
    qemuArgsEl.textContent = result.qemuArgsText;
    specNote.textContent = result.release.note;
  }

  function wireCopyButton(button, getText, defaultLabel) {
    if (!button) return;
    button.addEventListener("click", async function () {
      const text = getText();
      try {
        await navigator.clipboard.writeText(text);
        button.textContent = "Copied";
        window.setTimeout(function () {
          button.textContent = defaultLabel;
        }, 1600);
      } catch (_) {
        button.textContent = "Copy manually";
        window.setTimeout(function () {
          button.textContent = defaultLabel;
        }, 1600);
      }
    });
  }

  if (ipadSelect && macosSelect) {
    ipadSelect.addEventListener("change", renderSpecCalculator);
    macosSelect.addEventListener("change", renderSpecCalculator);
    renderSpecCalculator();
  }

  wireCopyButton(copyQemuBtn, function () {
    return qemuArgsEl ? qemuArgsEl.textContent : "";
  }, "Copy args");

  wireCopyButton(copyBuildBtn, function () {
    return buildCmdEl ? buildCmdEl.textContent : "";
  }, "Copy command");
})();
