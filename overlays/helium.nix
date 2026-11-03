{ inputs, ... }: {
  den.overlays.helium =
    { final, prev, ... }:
    let
      heliumOverlay = inputs.helium-nix.overlays.default final prev;
      inherit (prev)
        lib
        vulkan-loader
        libGL
        addDriverRunpath
        gtk3
        gdk-pixbuf
        ;
    in
    {
      helium = heliumOverlay.helium.overrideAttrs (
        _finalAttrs: prevAttrs: {
          postFixup =
            # bash
            ''
              ${prevAttrs.postFixup or ""}
              # The bundled Vulkan loader finds only SwiftShader. NixOS's finds the
              # GPU drivers in /run/opengl-driver. Only WebGPU uses it, because
              # wayland_surface_factory.cc rejects --enable-features=Vulkan.
              ln -sfn ${lib.getLib vulkan-loader}/lib/libvulkan.so.1 $out/opt/helium/libvulkan.so.1
              wrapProgram $out/bin/helium \
                --prefix LD_LIBRARY_PATH : ${
                  lib.makeLibraryPath [
                    libGL
                    vulkan-loader
                    gtk3
                    gdk-pixbuf
                  ]
                } \
                --prefix LD_LIBRARY_PATH : ${addDriverRunpath.driverLink}/lib \
                --prefix XDG_DATA_DIRS : ${addDriverRunpath.driverLink}/share
            '';
        }
      );
    };
}
