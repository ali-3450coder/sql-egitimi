-- ============================================================
-- SQL EĞİTİM SEED ŞEMASI — PostgreSQL 17
-- Her modül bu şemayı kullanır. Bir kez çalıştır.
-- Sıfırlama: DROP SCHEMA egitim CASCADE; sonra tekrar çalıştır.
-- ============================================================

DROP SCHEMA IF EXISTS egitim CASCADE;
CREATE SCHEMA egitim;
SET search_path = egitim;

-- ─── Kategoriler (self-referencing FK — recursive CTE için) ──
CREATE TABLE kategoriler (
    id          SERIAL PRIMARY KEY,
    ad          VARCHAR(100) NOT NULL,
    ust_id      INT REFERENCES kategoriler(id) ON DELETE SET NULL,
    olusturma   TIMESTAMPTZ DEFAULT NOW()
);

-- ─── Kullanıcılar ─────────────────────────────────────────────
CREATE TABLE kullanicilar (
    id            SERIAL PRIMARY KEY,
    email         VARCHAR(255) UNIQUE NOT NULL,
    isim          VARCHAR(100) NOT NULL,
    soyisim       VARCHAR(100) NOT NULL,
    sifre_hash    CHAR(64) NOT NULL,
    rol           VARCHAR(20) NOT NULL DEFAULT 'musteri'
                    CHECK (rol IN ('musteri', 'admin', 'satici')),
    aktif         BOOLEAN NOT NULL DEFAULT TRUE,
    kayit_tarihi  TIMESTAMPTZ DEFAULT NOW()
);

-- ─── Adresler ─────────────────────────────────────────────────
CREATE TABLE adresler (
    id              SERIAL PRIMARY KEY,
    kullanici_id    INT NOT NULL REFERENCES kullanicilar(id) ON DELETE CASCADE,
    baslik          VARCHAR(50) NOT NULL,
    sokak           VARCHAR(255) NOT NULL,
    sehir           VARCHAR(100) NOT NULL,
    posta_kodu      VARCHAR(10),
    ulke            VARCHAR(50) NOT NULL DEFAULT 'Türkiye',
    varsayilan      BOOLEAN NOT NULL DEFAULT FALSE
);

-- ─── Ürünler ──────────────────────────────────────────────────
CREATE TABLE urunler (
    id              SERIAL PRIMARY KEY,
    kategori_id     INT REFERENCES kategoriler(id) ON DELETE SET NULL,
    satici_id       INT REFERENCES kullanicilar(id) ON DELETE SET NULL,
    ad              VARCHAR(255) NOT NULL,
    aciklama        TEXT,
    fiyat           NUMERIC(10,2) NOT NULL CHECK (fiyat >= 0),
    stok_adedi      INT NOT NULL DEFAULT 0 CHECK (stok_adedi >= 0),
    aktif           BOOLEAN NOT NULL DEFAULT TRUE,
    olusturma       TIMESTAMPTZ DEFAULT NOW(),
    guncelleme      TIMESTAMPTZ DEFAULT NOW()
);

-- ─── Siparişler ───────────────────────────────────────────────
CREATE TABLE siparisler (
    id              SERIAL PRIMARY KEY,
    kullanici_id    INT NOT NULL REFERENCES kullanicilar(id),
    adres_id        INT REFERENCES adresler(id) ON DELETE SET NULL,
    durum           VARCHAR(30) NOT NULL DEFAULT 'beklemede'
                      CHECK (durum IN ('beklemede','odendi','hazirlaniyor',
                                       'kargolandi','teslim_edildi','iptal')),
    toplam_tutar    NUMERIC(12,2) NOT NULL CHECK (toplam_tutar >= 0),
    olusturma       TIMESTAMPTZ DEFAULT NOW(),
    guncelleme      TIMESTAMPTZ DEFAULT NOW()
);

-- ─── Sipariş Kalemleri ────────────────────────────────────────
CREATE TABLE siparis_kalemleri (
    id              SERIAL PRIMARY KEY,
    siparis_id      INT NOT NULL REFERENCES siparisler(id) ON DELETE CASCADE,
    urun_id         INT NOT NULL REFERENCES urunler(id),
    miktar          INT NOT NULL CHECK (miktar > 0),
    birim_fiyat     NUMERIC(10,2) NOT NULL CHECK (birim_fiyat >= 0),
    UNIQUE(siparis_id, urun_id)
);

-- ─── Ödemeler ─────────────────────────────────────────────────
CREATE TABLE odemeler (
    id              SERIAL PRIMARY KEY,
    siparis_id      INT NOT NULL REFERENCES siparisler(id),
    yontem          VARCHAR(30) NOT NULL
                      CHECK (yontem IN ('kredi_karti','havale','kapida_odeme')),
    tutar           NUMERIC(12,2) NOT NULL CHECK (tutar > 0),
    durum           VARCHAR(20) NOT NULL DEFAULT 'beklemede'
                      CHECK (durum IN ('beklemede','basarili','basarisiz','iade')),
    islem_tarihi    TIMESTAMPTZ DEFAULT NOW()
);

-- ─── Yorumlar ─────────────────────────────────────────────────
CREATE TABLE yorumlar (
    id              SERIAL PRIMARY KEY,
    urun_id         INT NOT NULL REFERENCES urunler(id) ON DELETE CASCADE,
    kullanici_id    INT NOT NULL REFERENCES kullanicilar(id) ON DELETE CASCADE,
    puan            SMALLINT NOT NULL CHECK (puan BETWEEN 1 AND 5),
    baslik          VARCHAR(200),
    icerik          TEXT,
    onaylandi       BOOLEAN NOT NULL DEFAULT FALSE,
    olusturma       TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE(urun_id, kullanici_id)
);

-- ─── İndeksler (M10'da açılacak — şimdi kasıtlı kapalı) ──────
-- CREATE INDEX ON urunler(kategori_id);
-- CREATE INDEX ON siparisler(kullanici_id);
-- CREATE INDEX ON siparis_kalemleri(siparis_id);
-- CREATE INDEX ON yorumlar(urun_id);

COMMENT ON SCHEMA egitim IS 'SQL Egitim Seed Semasi v1.0 — PostgreSQL 17';

SELECT 'Schema egitim olusturuldu: ' ||
       (SELECT count(*) FROM information_schema.tables
        WHERE table_schema = 'egitim') || ' tablo' AS durum;
