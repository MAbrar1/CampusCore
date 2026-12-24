# Windows packaging (FND-06)

| File | Purpose |
|---|---|
| `campuscore.iss` | Inno Setup script for the desktop app, with an optional Edge Node service task |
| `build.ps1` | Builds the Flutter Windows release, the Go Edge Node, then compiles the installer |
| `install-edge-node.ps1` | Registers, updates, reports or removes the Campus Edge Node service |

```powershell
# Desktop app + Edge Node + installer (requires Inno Setup 6)
powershell -ExecutionPolicy Bypass -File infra/windows/build.ps1

# Packaging iteration only (reuse an existing Flutter build)
powershell -ExecutionPolicy Bypass -File infra/windows/build.ps1 -SkipFlutter

# Edge Node service
powershell -ExecutionPolicy Bypass -File infra/windows/install-edge-node.ps1 -Action Install
powershell -ExecutionPolicy Bypass -File infra/windows/install-edge-node.ps1 -Action Status
powershell -ExecutionPolicy Bypass -File infra/windows/install-edge-node.ps1 -Action Uninstall
```

## What is verified, and what is not

* The Flutter Windows release build is produced by `build.ps1` and is the input to the
  installer. A machine without the Visual Studio C++ workload fails loudly.
* **Inno Setup is not installed on the current workstation**, so `build.ps1` reports
  `RESULT: UNSIGNED BUILD, NO INSTALLER (ISCC missing)` and stops. Installing Inno Setup 6
  is the only remaining step to produce the unsigned test installer.
* The PowerShell scripts are syntax-checked with the PowerShell parser. Their *effects*
  (service registration, installer execution) are not run here.

## Open qualification items (do not mark done without them)

1. **Code signing.** A Windows code-signing certificate and a key-custody decision (KMS or
   HSM) are required before any production build (`PRODUCT_SPEC` §15). The installer script
   deliberately contains no certificate path, password or thumbprint.
2. **Unsigned test install.** Produce it on a machine with Inno Setup, then test install,
   upgrade and uninstall on a clean Windows 10 and Windows 11 image.
3. **Edge Node identity.** The service runs as `LocalSystem` by default only because it
   must bind LAN ports. Switch to a dedicated virtual service account, restrict the port
   and document the firewall rule before rollout.
4. **MSIX alternative.** Evaluate MSIX against Inno Setup for managed deployment and
   per-machine updates; the decision belongs in an ADR.
5. **No tenant identity in the installer.** The package never contains a school name, logo
   or colour. Identity is entered by the Tenant Admin after first sign-in.
