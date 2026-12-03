{ inputs, ... }:
{
  den.overlays.noctalia =
    { final, prev }:
    {
      # Upstream's overlay leaves cudaSupport at config.cudaSupport. The package no
      # longer uses it but warns when it's true, as in pkgsCuda.
      noctalia = final.callPackage "${inputs.noctalia}/nix/package.nix" {
        rev = inputs.noctalia.shortRev or inputs.noctalia.dirtyShortRev or "unknown";
        cudaSupport = false;
      };
    };
}
