{
  writeShellApplication,
  python3,
  chntpw,
}:
writeShellApplication {
  name = "sync-bt-keys";
  runtimeInputs = [ chntpw ];
  text = ''
    exec ${python3}/bin/python3 ${./sync-bt-keys.py} "$@"
  '';
  meta = {
    description = "Sync Bluetooth BR/EDR link keys between BlueZ and a mounted Windows install";
    mainProgram = "sync-bt-keys";
  };
}
