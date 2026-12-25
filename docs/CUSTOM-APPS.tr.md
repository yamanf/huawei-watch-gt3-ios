# iPhone'a bağlı Watch GT 3'e kendi uygulamanı yükle

[English](CUSTOM-APPS.md)

Sıfırdan, iPhone ile eşleşmiş bir GT 3'te çalışan kendi uygulamamıza giden yolun kısa hâli. Android telefon ya da AppGallery'de yayın gerekmez.
Ayrıntılı kaynak, asıl projenin İngilizce [geliştirici rehberidir](DEVELOPMENT.md). Bu sayfa hangi işin hangi sırayla yapıldığını ve bizi nelerin uğraştırdığını anlatır.

**Nasıl çalışıyor:** JavaScript ile küçük bir HarmonyOS *lite* uygulaması yazarsın, Huawei'den aldığın ve **senin** saatinin yazılı olduğu ücretsiz geliştirme profiliyle imzalarsın,
HuaSideload iPhone uygulamasının içine koyarsın, o da Bluetooth ile saate gönderir. İmzalı bir `.bin` yalnızca profilindeki saatlerde çalışır, bu yüzden herkes kendi dosyasını derler.

## 1. Mac'i hazırla

Xcode, ücretsiz bir Apple hesabı, ücretsiz bir Huawei geliştirici hesabı, OpenHarmony SDK (API 9), Node.js **16** ve Java 17 gerekir
([nereden alınır](DEVELOPMENT.md#1-requirements)).

```bash
brew install xcodegen openjdk@17
export PATH="$(brew --prefix openjdk@17)/bin:$PATH"
export NODE16="$HOME/path/to/node16/bin/node"      # daha yeni bir Node, createHash hatasıyla durur
```

## 2. HuaSideload'u iPhone'a kur ve saati eşleştir

1. `Config/local.env.example` dosyasını `Config/local.env` olarak kopyala; Apple takım kimliğini ve kendine ait bir paket kimliği yaz.
2. `./generate.sh` çalıştır, `HuaSideload.xcodeproj` dosyasını aç ve iPhone'da başlat. Ücretsiz Apple hesabıyla 7 gün geçerlidir, sonra yeniden başlatman gerekir.
3. Uygulamanın saat sekmesinden eşleştir. Saat Huawei Health ile kurulduysa **Send setup after pairing** (eşleştirmeden sonra kurulum gönder) kapalı kalsın.
4. Aynı sekmede kimliği göster ve saatin UDID'sini kopyala.

## 3. Saati ve uygulamayı Huawei'ye kaydet

Bir kez: anahtar, sertifika ve saat. Her uygulama için: paket adıyla bir uygulama kaydı ve bir **geliştirme (debug) profili**.
Adımlar [geliştirici rehberi 2.1'de](DEVELOPMENT.md#21-huawei-developer-account-and-signing-once). Profili `signing/profiles/<paket adı>.p7b` olarak kaydet.

- Bir profil tek bir paket adı içindir. İkinci uygulama ikinci profil ister.
- Bizim sertifikamız ve profillerimiz bir yıl geçerliydi.
- `signing/` içindekiler depoya girmez. Anahtarı ve parolasını sohbetlere ve ekran görüntülerine koyma.

## 4. Uygulamayı yaz

```bash
cp -R watch-apps/sample watch-apps/my-app
python3 tools/make-app-icon.py watch-apps/my-app 2A6FDB
```

`watch-apps/my-app/entry/src/main/config.json` içindeki `bundleName` 3. adımdaki paket adın, `resources/base/element/string.json` içindeki `app_name` ise `My App` olsun.
Açılış sayfası `pages/index` olduğu gibi kalsın. `pages/main` içine, telefona da selam veren bir sayaç:

`main.hml`
```html
<div class="container">
    <text class="title">{{count}}</text>
    <text class="reply">{{reply}}</text>
    <div class="button" onclick="add"><text class="label">+1</text></div>
    <div class="button" onclick="ask"><text class="label">Selam ver</text></div>
</div>
```

`main.js`
```js
import bridge from '../../common/bridge.js';

export default {
    data: { count: 0, reply: '' },
    onInit() {
        var that = this;
        bridge.listen(function (message) { if (message.t === 'hello') { that.reply = message.s || ''; } });
        bridge.start();
    },
    onDestroy() { bridge.listen(null); },
    add() { this.count = this.count + 1; },
    ask() { bridge.send({ t: 'hello' }, function () {}); }
};
```

Çalışan örnekler: [`watch-apps/sample`](../watch-apps/sample) (en küçüğü), [`watch-apps/home`](../watch-apps/home) (listeler, renk çarkı, teker, önbellek) ve
[`watch-apps/mac-link`](../watch-apps/mac-link) (mesajlaşma, onay sayfaları).

## 5. Derle ve yükle

```bash
tools/build-watch-app.sh watch-apps/my-app
python3 tools/check-watch-bin.py "WatchApps/My App.bin"
```

Sonra `./generate.sh` çalıştırıp iPhone uygulamasını yeniden başlat; uygulaman yükleme sekmesindeki saat uygulamaları listesinde çıkar. Ya da `.bin` dosyasını iPhone'a kopyalayıp dosyadan yükle.
Her güncellemede `config.json` içindeki `version.code` değerini artır.

## 6. Ağır işi telefona bırak

Bu düzende saat uygulaması internete yalnızca iPhone üzerinden ulaşır. Bir `WatchFeature` yaz ([2.4](DEVELOPMENT.md#24-talking-to-the-phone)): saat kısa bir JSON mesajı yollar,
iPhone sunucuya sorar, anahtar zincirini okur ya da konuşmayı dinler ve kısa bir cevap döner. Anahtarlar telefonda kalsın.

## Bizi uğraştıranlar

| Gördüğümüz | Nedeni |
|---|---|
| %10'dan hemen sonra 103 | paket adı, profil ya da saatin UDID'si uyuşmuyor |
| %60 civarında 103 | saat kodu dönüştüremedi: düzenli ifade (regex) sabiti ya da yaklaşık 48 KB belleğe sığmayan kod. Derleme aracı artık ikisini de yakalıyor |
| Siyah ekran | kod `--compress` ile küçültülmüş ya da bilinmeyen bir modül eklenmiş |
| Yalnızca başlık görünüyor | `if="{{x}}"` metin almış; gerçek `true` ya da `false` ister |
| Boş liste | `list-item` için sabit `height` yok (büyük olasılıkla; ekleyince düzeldi) |
| "Bağlantı yok" | HuaSideload iPhone'da yukarı kaydırılıp kapatılmış; bir kez aç |
| Hâlâ eski sürüm açılıyor | yükleme 103 ile bitmiş ya da `version.code` artırılmamış |

Teker: gizli bir `slider` ya da bir `list`, `this.$refs.ad.rotation({ focus: true })` ile tekeri alır. Örneği `watch-apps/home` içinde.
