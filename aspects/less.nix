{
  den.aspects.less.homeManager = {
    # Helix-style keys. `g` becomes a prefix, and help stays on `H`. h/l/gh/gl
    # scroll only chopped lines, so toggle chopping with `-S` inside less.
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
