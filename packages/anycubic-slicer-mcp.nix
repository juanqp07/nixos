{
  lib,
  python3Packages,
  fetchFromGitHub,
}:

python3Packages.buildPythonApplication (finalAttrs: {
  pname = "anycubic-slicer-mcp";
  version = "1.4.2";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "pri-te-sh";
    repo = "anycubic-slicer-mcp";
    rev = "8849603e9dae40ff7bf83fb05da1f8b6cc463890";
    hash = "sha256-u/lk58SAfFQPGDBrN1o0YE2nNdP0i9R3HmPnzEzUx/0=";
  };

  # Soporte Linux para Anycubic Slicer Next instalado como Flatpak:
  # rutas del sandbox, perfiles, claves de configuración y directorios temporales.
  patches = [ ./anycubic-slicer-mcp-linux.patch ];

  build-system = [ python3Packages.hatchling ];

  dependencies = with python3Packages; [
    mcp_1
    numpy
    pillow
    httpx
    paho-mqtt
    cryptography
  ];

  nativeCheckInputs = [ python3Packages.pytestCheckHook ];
  disabledTestPaths = [ "tests/test_slicer_integration.py" ];

  pythonImportsCheck = [ "anycubic_slicer_mcp" ];

  meta = {
    description = "MCP server that lets AI agents slice, preview, diagnose and optimise 3D prints with Anycubic Slicer Next";
    homepage = "https://github.com/pri-te-sh/anycubic-slicer-mcp";
    license = lib.licenses.mit;
    mainProgram = "anycubic-slicer-mcp";
    platforms = lib.platforms.linux;
  };
})
