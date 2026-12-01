# Actualizaciones de Arcane en Atlas y Pico

GitHub es la única fuente de verdad de la configuración NixOS. Atlas y Pico
solo descargan cambios: el mantenimiento nunca edita los archivos del flake,
hace commits ni sube cambios desde los servidores.

Arcane se declara mediante imágenes OCI fijadas por digest. NixOS gestiona el
ciclo de vida del Manager en Atlas y del Agent en Pico; no actualices esos
contenedores manualmente con Docker ni habilites el actualizador interno del
Manager.

## Imágenes y canales

- **Manager (Atlas):** canal estable oficial `ghcr.io/getarcaneapp/manager:latest`,
  fijado por un digest inmutable.
- **Agent (Pico):** versión estable explícita `ghcr.io/getarcaneapp/agent:vX.Y.Z`,
  también fijada por digest y sincronizada con la versión real del Manager.
- **Builds preliminares:** Arcane publica las versiones de prueba con el tag
  `:next`; no se usa en estos hosts.
- El digest evita que una generación ya construida cambie de contenido si el
  tag móvil `:latest` se actualiza en el registry.

La documentación oficial usa `:latest` para la instalación normal y `:next`
para builds de previsualización:
- [Instalación oficial](https://getarcane.app/docs/get-started/installation)
- [Builds preliminares](https://getarcane.app/docs/get-started/preview-builds)

## Flujo de actualización

### 1. Actualizar Manager y Agent mediante GitHub Actions

El workflow `.github/workflows/update-arcane.yml` comprueba cada día las releases
estables oficiales de Arcane y también admite ejecución manual desde GitHub
Actions. No necesita acceder a Atlas ni a la red privada.

La versión estable que corresponde al digest del Manager se registra en el
comentario `Stable release represented by this digest` de
`modules/atlas/arcane.nix`. El workflow comprueba que Manager y Agent ya
declaran la misma versión, selecciona la release estable más reciente de esa
misma versión principal y resuelve **ambos digests** en GHCR:

- Manager: `ghcr.io/getarcaneapp/manager:latest@sha256:...`.
- Agent: `ghcr.io/getarcaneapp/agent:vX.Y.Z@sha256:...`.

El workflow resuelve y valida los dos manifiestos antes de modificar cualquier
archivo. Si el tag del Agent no existe, un digest no es válido o las versiones
declaradas ya estaban desalineadas, la ejecución falla sin abrir una PR parcial.
Las migraciones entre versiones principales se detienen para revisión manual.

Cuando detecta cambios, crea o actualiza una única PR que modifica
`modules/atlas/arcane.nix` y `hosts/zimablade/configuration.nix`. Después
lanza `nixos-check.yml` contra la rama de actualización. No fusiona la PR ni
despliega nada.

El actualizador OCI genérico excluye tanto Manager como Agent: sus referencias
solo se modifican juntas mediante este workflow.

### 2. Aplicar los dos cambios en Atlas y Pico

Después de revisar y fusionar la PR, actualiza ambos servidores desde sus
checkouts de GitHub:

En Atlas:

```bash
git pull --ff-only
nix-maintain
```

En Pico:

```bash
git pull --ff-only
nix-maintain
```

Cada servidor construye su nueva generación con `operation = "boot"`. Antes
de aplicar una generación cuyo digest de Arcane cambia, ejecuta su copia de
seguridad correspondiente y cancela el mantenimiento si el backup falla:

- Atlas: `scripts/backup-arcane.sh`, con PostgreSQL, volumen `arcane-data`,
  proyectos y archivos de entorno.
- Pico: `scripts/backup-arcane-agent.sh`, con volumen `arcane-agent-data`,
  `agent.env` y la imagen anterior.

Cuando los dos mantenimientos hayan preparado sus generaciones, activa primero
Atlas:

```bash
sudo reboot
```

Comprueba que el Manager ya ejecuta la versión objetivo:

```bash
curl -fsS http://192.168.1.143:3552/api/app/version
```

A continuación reinicia Pico para que el Agent arranque con la misma versión
que el Manager:

```bash
sudo reboot
```

Las dos imágenes y versiones se publican en una única PR y se preparan en la
misma ventana de mantenimiento. El orden de arranque Atlas → Pico es
intencionado: evita que el Agent nuevo intente conectarse a un Manager que aún
no se ha actualizado. No se reinician los equipos automáticamente.

## Comportamiento del mantenimiento

`nix-maintain` y `nix-maintain update` no actualizan ni escriben las referencias
de Arcane en Atlas o Pico. Solo aplican el estado que ya existe en GitHub.

Las copias de seguridad se crean en cada servidor justo antes de activar una
generación cuyo digest de Arcane cambia. Si una copia falla, la generación de
ese servidor no se aplica. No se crean copias adicionales cuando el digest del
contenedor ya coincide con el de la configuración declarada.

No ejecutes los scripts `update-arcane.py` ni
`update-arcane-agent.py` en Atlas o Pico: son utilidades manuales del checkout
central. El flujo normal actualiza Manager y Agent juntos mediante GitHub
Actions y una única PR.

## Ubicación y contenido de las copias

### Manager en Atlas

Las copias se guardan en
`/mnt/datos/AppData/arcane/backups/<fecha-UTC>.<sufijo>/` e incluyen:

- Dump lógico de PostgreSQL (`arcane-postgres`).
- Volumen Docker `arcane-data`.
- Directorio de proyectos `/mnt/datos/arcane/projects`.
- `arcane.env` y `postgres.env`.
- Declaración `modules/atlas/arcane.nix`.
- `container-image.txt` con la referencia exacta de la imagen que estaba ejecutándose.

El script detiene el servicio del Manager durante la copia y lo restaura
mediante systemd. Los contenedores gestionados por `oci-containers` se recrean
con systemd; no uses `docker start` para recuperarlos.

### Agent en Pico

Las copias se guardan en
`/var/lib/arcane-agent/backups/<fecha-UTC>.<sufijo>/` e incluyen:

- Volumen Docker `arcane-agent-data`.
- Archivo privado `agent.env` con el token de inscripción.
- Declaración `hosts/zimablade/configuration.nix`.
- Referencia de imagen del Agent en ejecución.

El script detiene el Agent durante la copia y lo restaura mediante systemd. La
carpeta `/var/lib/dockge/stacks` no se elimina ni se incluye en el backup.

Los backups contienen secretos: mantenlos fuera de Git y conserva sus permisos
restringidos.

## Migraciones principales

Las actualizaciones entre versiones principales no se aplican automáticamente.
La migración de Arcane 2 a 3 ya está aplicada; para futuras migraciones sigue
las instrucciones oficiales y realiza primero una copia completa.

- [Migrar a Arcane 3](https://getarcane.app/docs/get-started/migrate-v3)
- [Agentes remotos](https://getarcane.app/docs/remote/agents)
- [Notas de versión](https://getarcane.app/changelog)
