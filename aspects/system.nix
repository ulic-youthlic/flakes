{
  den.aspects.system = {
    nixos =
      { lib, ... }:
      {
        services.dbus.implementation = "broker";

        # The release of each host's first install. A host installed from a
        # later release sets its own.
        system.stateVersion = lib.mkDefault "24.11";
      };
    homeManager =
      { lib, ... }:
      {
        # A user whose home started on a later release sets their own.
        home.stateVersion = lib.mkDefault "24.11";
        programs.home-manager.enable = true;
      };
  };
}
