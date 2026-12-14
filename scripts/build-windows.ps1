$ErrorActionPreference = 'Stop'
Set-Location "$PSScriptRoot/.."
cargo build --locked --manifest-path core/Cargo.toml --release --jobs 2
if ($LASTEXITCODE) { exit $LASTEXITCODE }
dotnet publish windows/PaperClip.csproj -c Release -r win-x64 --self-contained -o dist/windows
if ($LASTEXITCODE) { exit $LASTEXITCODE }
