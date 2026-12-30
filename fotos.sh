# Compila para o simulador, abre cada tela e tira uma foto.
set -eo pipefail
xcodebuild -project Copiloto.xcodeproj -scheme Copiloto -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath ds CODE_SIGNING_ALLOWED=NO build 2>&1 | tee saida/debug.txt | grep -E "error:|BUILD" | sort -u
app=com.gustavo.copiloto
id=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
v=lambda k:[int(n) for n in k.split('iOS-')[1].split('-')]
k,d=max(((k,[x for x in l if x['name'].startswith('iPhone')]) for k,l in json.load(sys.stdin)['devices'].items() if 'iOS-' in k),key=lambda t:(bool(t[1]),v(t[0])))
x=([x for x in d if x['name'].endswith('Pro')] or d)[-1]
print(k.split('.')[-1],x['name'],file=sys.stderr); print(x['udid'])")
xcrun simctl boot $id; xcrun simctl bootstatus $id -b
xcrun simctl install $id ds/Build/Products/Debug-iphonesimulator/Copiloto.app
xcrun simctl privacy $id grant location $app
xcrun simctl location $id set -5.0892,-42.8016
xcrun simctl status_bar $id override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
foto() { # nome, cena, aparência (1 dia, 2 noite), espera
  xcrun simctl launch --terminate-running-process $id $app -cena $2 -aparencia $3 -AppleLanguages "(pt-BR)" -AppleLocale pt_BR > /dev/null
  sleep $4; xcrun simctl io $id screenshot saida/$1.png > /dev/null 2>&1; echo $1
}
foto aquecer inicio 2 20
trilho() { xcrun simctl location $id start --speed=${1:-13} --interval=1 -5.0892,-42.8016 -5.0861,-42.8024 -5.0835,-42.8010 -5.0800,-42.7985 || echo 'GPS andando falhou'; }
foto parada parada 2 30
trilho 13; foto andando andando 2 40; xcrun simctl location $id clear || true; xcrun simctl location $id set -5.0892,-42.8016
# de novo num iPhone de outro tamanho (o 13 Pro tem 844 pontos de altura, como os "e")
(
  id=$(xcrun simctl list devices available | grep -E 'iPhone 1[67]e ' | tail -1 | grep -oE '[0-9A-F-]{36}'); [ -n "$id" ] || exit 0
  xcrun simctl boot $id; xcrun simctl bootstatus $id -b > /dev/null; xcrun simctl install $id ds/Build/Products/Debug-iphonesimulator/Copiloto.app
  xcrun simctl privacy $id grant location $app; xcrun simctl location $id set -5.0892,-42.8016
  foto parada-844 parada 2 35; trilho 13; foto andando-844 andando 1 40
  for x in parada andando; do cp "$(xcrun simctl get_app_container $id $app data)/Documents/camera-$x.txt" saida/camera-$x-844.txt; done; xcrun simctl shutdown $id
) || echo 'outro tamanho falhou'
cp "$(xcrun simctl get_app_container $id $app data)"/Documents/camera-*.txt saida/ || true
foto rota-n rota 2 24; sleep 22; xcrun simctl io $id screenshot saida/rota-n2.png; foto rota-d rota 1 30
foto previa-n previa 2 15
# passeio de verdade: o simulador anda pela cidade e o GPS do app acompanha
printf -- '-5.0892,-42.8016\n-5.0861,-42.8024\n-5.0835,-42.8010\n-5.0800,-42.7985\n' | xcrun simctl location $id start --speed=13 --interval=1 - || echo 'GPS andando falhou'
foto livre livre 2 32; xcrun simctl location $id set -5.0892,-42.8016
foto inicio-n inicio 2 12; foto inicio-d inicio 1 12; foto resumo resumo 2 14; foto enviar enviar 2 16; foto ajustes ajustes 2 10; foto area area 1 18; foto mapas mapas 1 100
cp ~/Library/Logs/DiagnosticReports/Copiloto*.ips saida/ 2>/dev/null || true
