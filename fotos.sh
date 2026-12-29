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
foto aquecer inicio 2 25
foto inicio-n inicio 2 14; foto inicio-d inicio 1 14
foto busca busca 2 16; foto previa-n previa 2 18; foto previa-d previa 1 18
foto rota-n rota 2 26; sleep 25; xcrun simctl io $id screenshot saida/rota-n2.png; foto rota-d rota 1 26
# passeio de verdade: o simulador anda pela cidade e o GPS do app acompanha
xcrun simctl location $id start --speed=13 --interval=1 -5.0892,-42.8016 -5.0861,-42.8024 -5.0835,-42.8010 -5.0800,-42.7985
foto livre livre 2 32; xcrun simctl location $id set -5.0892,-42.8016
foto passeios passeios 2 12; foto tudo tudo 2 12; foto passeios-d passeios 1 12
foto resumo resumo 2 16; foto analise analise 2 16; foto enviar enviar 2 20; foto ajustes ajustes 2 11; foto ajustes-d ajustes 1 11
cp ~/Library/Logs/DiagnosticReports/Copiloto*.ips saida/ 2>/dev/null || true
