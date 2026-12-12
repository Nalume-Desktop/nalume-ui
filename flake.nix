{
  inputs = {
    nalume-dev.url = "github:Nalume-Desktop/nalume-dev";
    nixpkgs.follows = "nalume-dev/nixpkgs";
  };

  outputs = {
    nalume-dev,
    nixpkgs,
    ...
  }: let
    forAllSystems = nixpkgs.lib.genAttrs [
      "aarch64-linux"
      "x86_64-linux"
    ];
  in {
    devShells = forAllSystems (system: {
      default = nalume-dev.devShells.${system}.default;
    });
  };
}
