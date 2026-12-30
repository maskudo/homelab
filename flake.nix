{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];

      forAllSystems =
        f:
        nixpkgs.lib.genAttrs systems (
          system:
          f {
            pkgs = import nixpkgs {
              inherit system;
            };
          }
        );
    in
    {
      devShells = forAllSystems (
        { pkgs }:
        {
          default = pkgs.mkShell {
            buildInputs = with pkgs; [
              # secrets
              age
              sops
              ssh-to-age

              # k8s + gitops
              kubectl
              kustomize
              kubernetes-helm
              argocd

              # CI parity (match .github/workflows/validate.yml)
              conftest
              kubeconform
              yamllint
              gitleaks

              # git hooks (see lefthook.yml); run `lefthook install` once per clone
              lefthook
            ];
          };
        }
      );
    };
}
