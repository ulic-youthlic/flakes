{
  den.aspects.less.homeManager = {
    # Helix-style keys on top of less's defaults, which already cover j/k,
    # C-d/C-u, C-f/C-b, /, ?, n/N and :q. `g` becomes a prefix like Helix's
    # goto mode, and `h` replaces help, which stays on `H`. h/l/gh/gl only
    # scroll chopped lines; toggle chopping by typing `-S` inside less.
    programs.less = {
      enable = true;
      config = ''
        #command
        gg goto-line
        ge goto-end
        gh no-scroll
        gl end-scroll
        h left-scroll
        l right-scroll
      '';
    };
  };
}
