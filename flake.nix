{
  description = "Dev shell and Linting";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    precommit = {
      url = "github:FredSystems/pre-commit-checks";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      precommit,
      ...
    }:
    let
      systems = precommit.lib.supportedSystems;
      inherit (nixpkgs) lib;
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          overlays = [ precommit.overlays.rust ];
        };

      # The one Rust toolchain: package build, dev shell and lint hooks.
      rustToolchainFor = system: (pkgsFor system).rust-bin.fromRustupToolchainFile ./rust-toolchain.toml;
    in
    {
      ##########################################################################
      ## PACKAGES
      ##########################################################################
      packages = lib.genAttrs systems (
        system:
        let
          pkgs = pkgsFor system;
          rustToolchain = rustToolchainFor system;
          rustPlatform = pkgs.makeRustPlatform {
            cargo = rustToolchain;
            rustc = rustToolchain;
          };
        in
        rec {
          zab-bid = rustPlatform.buildRustPackage {
            pname = "zab-bid";
            version = "0.1.0";

            src = ./.;

            cargoLock = {
              lockFile = ./Cargo.lock;
            };

            nativeBuildInputs = [
              pkgs.pkg-config
            ];

            # diesel's `mysql` and `sqlite` backends link the system client
            # libraries (mysqlclient-sys, libsqlite3-sys via pkg-config).
            buildInputs = [
              pkgs.mariadb-connector-c
              pkgs.sqlite
            ];

            meta = with pkgs.lib; {
              description = "Bidding tool";
              homepage = "https://github.com/fredsystems/zabbid";
              license = licenses.mit;
              platforms = platforms.linux;
              maintainers = [ maintainers.fredclausen ];
            };
          };

          default = zab-bid;
        }
      );

      ##########################################################################
      ## APPS (nix run .)
      ##########################################################################
      apps = lib.genAttrs systems (system: {
        default = {
          type = "app";
          program = "${self.packages.${system}.default}/bin/zabbid";
        };
      });

      ##########################################################################
      ## CHECKS
      ##########################################################################
      checks = lib.genAttrs systems (system: {
        pre-commit = precommit.lib.mkCheck {
          inherit system;

          src = ./.;

          check_rust = true;
          rustToolchain = rustToolchainFor system;
          check_python = true;
          check_javascript = true;

          enableXtask = true;

          extraExcludes = [
            ".dictionary.txt"
            "typos.toml"
          ];
        };
      });

      ##########################################################################
      ## DEV SHELLS
      ##########################################################################
      devShells = lib.genAttrs systems (
        system:
        let
          pkgs = pkgsFor system;
          chk = self.checks.${system}.pre-commit;
          rustToolchain = rustToolchainFor system;

          # diesel's mysql feature links against libmariadb at build and
          # test time.
          libPathPkgs = [ pkgs.mariadb-connector-c ];
        in
        {
          default = pkgs.mkShell {
            packages =
              with pkgs;
              [
                rustToolchain
                markdownlint-cli2
                cargo-deny
                cargo-machete
                typos
                # FIXME: nixpkgs cargo-llvm-cov 0.9.0 checkPhase fails (14 upstream tests).
                # Remove override once https://github.com/NixOS/nixpkgs/issues/576588 is fixed.
                (cargo-llvm-cov.overrideAttrs { doCheck = false; })
                sqlite
                nodejs
                diesel-cli
                docker
                mariadb.client
                mariadb
                pkg-config
                mariadb-connector-c
              ]
              ++ chk.enabledPackages;

            LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath libPathPkgs;

            shellHook = ''
              # Run git-hooks.nix / pre-commit setup
              ${chk.shellHook}

              # Your own extras
              alias pre-commit="pre-commit run --all-files"
              alias xtask="cargo run -p xtask --"
            '';
          };
        }
      );

    };
}
