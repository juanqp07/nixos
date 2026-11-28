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

Ejecuta los scripts de actualización desde el equipo principal, en tu copia de
trabajo del repositorio (por ejemplo, Elytra). Los scripts modifican únicamente
esa copia local; no despliegan, no hacen commits y no necesitan acceso de
escritura desde Atlas o Pico.

### 1. Actualizar el Manager

Desde el checkout principal:

```bash
python3 scripts/update-arcane.py
git diff -- modules/atlas/arcane.nix
```

El script consulta la versión que está ejecutando Atlas mediante
`/api/app/version`, busca la última release estable de la misma versión
principal y resuelve su digest en GHCR. Después cambia únicamente la referencia
del Manager a `:latest@sha256:...`. No permite saltar automáticamente a otra
versión principal.

Revisa el diff, confirma que la imagen sigue fijada por digest y haz commit/push
desde el equipo principal.

### 2. Aplicar el Manager en Atlas

En Atlas, descarga los cambios de GitHub y ejecuta el mantenimiento habitual:

```bash
git pull --ff-only
nix-maintain
```

Antes de aplicar una generación, el mantenimiento compara el digest declarado
con el de la imagen del contenedor en ejecución. Si cambia, ejecuta
`scripts/backup-arcane.sh` y exige que la copia termine correctamente antes de
preparar/aplicar la generación NixOS. La copia incluye PostgreSQL, el volumen
`arcane-data`, los proyectos, los archivos de entorno y la declaración Nix.

Con `system.autoUpgrade.operation = "boot"`, la nueva imagen queda preparada
para el siguiente arranque. Reinicia Atlas cuando puedas asumir el corte y
comprueba la versión real:

```bash
curl -fsS http://192.168.1.143:3552/api/app/version
```

No sincronices el Agent contra una versión del Manager que solo esté preparada
para arrancar: espera a que Atlas esté ejecutando la nueva versión.

### 3. Sincronizar el Agent de Pico

Cuando Atlas ya esté ejecutando la nueva versión, desde el checkout principal:

```bash
python3 scripts/update-arcane-agent.py
git diff -- hosts/zimablade/configuration.nix
```

El script consulta la versión real del Manager en Atlas y actualiza la imagen
del Agent a esa versión, con su digest correspondiente. Rechaza downgrades y
migraciones automáticas entre versiones principales.

Revisa el diff y haz commit/push desde el equipo principal. Después, en Pico:

```bash
git pull --ff-only
nix-maintain
```

Antes de aplicar un cambio de digest, el mantenimiento ejecuta
`scripts/backup-arcane-agent.sh`. La copia incluye el volumen
`arcane-agent-data`, el token privado `agent.env`, la declaración Nix y la
imagen que estaba ejecutándose.

Pico también usa la estrategia `boot`: reinicia el equipo cuando puedas asumir
el corte y comprueba en Arcane que el Agent vuelve a estar conectado.

## Comportamiento del mantenimiento

`nix-maintain` y `nix-maintain update` no actualizan ni escriben las referencias
de Arcane en Atlas o Pico. Solo aplican el estado que ya existe en GitHub.

Las copias de seguridad se crean en el servidor correspondiente, justo antes
de activar una generación cuyo digest de Arcane cambia. Si la copia falla,
la generación no se aplica. No se crean copias adicionales cuando el digest
del contenedor ya coincide con el de la configuración declarada.

No ejecutes los scripts `update-arcane.py` ni
`update-arcane-agent.py` en Atlas o Pico: son editores de la copia de trabajo
central y deben utilizarse desde el equipo que publica los cambios a GitHub.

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
