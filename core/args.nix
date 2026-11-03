{ inputs, ... }:
{
  # Libraries every flake module receives as arguments. Like any _module.args,
  # they can't be used in `imports`.
  _module.args = {
    kdl = inputs.nix-kdl.kdl;
  };
}
