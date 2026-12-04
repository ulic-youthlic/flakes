{
  den.overlays.editor-runtime = { idris2, prev }: {
    editor-runtime = prev.buildEnv {
      name = "editor-runtime";
      paths = with prev; [
        nixfmt
        idris2.idris2Packages.idris2Lsp
        lua-language-server
        bash-language-server
        shfmt
        hurl
        cmake-language-server
        kdlfmt
        rustfmt
        clang-tools
        libxml2
        typstyle
        pyright
        ruff
        yaml-language-server
        taplo
        markdown-oxide
        marksman
        nixd
        oxfmt
        alejandra
        vscode-langservers-extracted
        fish-lsp
        tailwindcss-language-server
        gopls
        golangci-lint-langserver
        tinymist
        delve
        lldb
        rust-analyzer
        nil
        haskell-language-server
        neocmakelsp
        jdt-language-server
        zls
        ty
        imagemagick
      ];
      postBuild = "";
    };
  };
}
