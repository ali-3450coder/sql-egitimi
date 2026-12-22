-- ============================================================
-- SQL EĞİTİM SEED ŞEMASI — SQLite 3.46
-- [SQLite] Tip farkları etiketli — M01'de karşılaştırmalı incelenir
-- ============================================================

PRAGMA foreign_keys = ON;  -- [SQLite] FK enforcement varsayılan KAPALI — açmak zorunlu

CREATE TABLE IF NOT EXISTS kategoriler (
    id        INTEGER PRIMARY KEY AUTOINCREMENT,  -- [SQLite] SERIAL → INTEGER PRIMARY KEY
    ad        TEXT NOT NULL,
    ust_id    INTEGER REFERENCES kategoriler(id) ON DELETE SET NULL,
    olusturma TEXT DEFAULT (datetime('now'))      -- [SQLite] TIMESTAMPTZ → TEXT ISO8601
);

CREATE TABLE IF NOT EXISTS kullanicilar (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    email         TEXT UNIQUE NOT NULL,
    isim          TEXT NOT NULL,
    soyisim       TEXT NOT NULL,
    sifre_hash    TEXT NOT NULL,
    rol           TEXT NOT NULL DEFAULT 'musteri'
                    CHECK (rol IN ('musteri','admin','satici')),
    aktif         INTEGER NOT NULL DEFAULT 1,     -- [SQLite] BOOLEAN → INTEGER (0/1)
    kayit_tarihi  TEXT DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS adresler (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    kullanici_id    INTEGER NOT NULL REFERENCES kullanicilar(id) ON DELETE CASCADE,
    baslik          TEXT NOT NULL,
    sokak           TEXT NOT NULL,
    sehir           TEXT NOT NULL,
    posta_kodu      TEXT,
    ulke            TEXT NOT NULL DEFAULT 'Türkiye',
    varsayilan      INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS urunler (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    kategori_id     INTEGER REFERENCES kategoriler(id) ON DELETE SET NULL,
    satici_id       INTEGER REFERENCES kullanicilar(id) ON DELETE SET NULL,
    ad              TEXT NOT NULL,
    aciklama        TEXT,
    fiyat           REAL NOT NULL CHECK (fiyat >= 0),   -- [SQLite] NUMERIC → REAL
    stok_adedi      INTEGER NOT NULL DEFAULT 0 CHECK (stok_adedi >= 0),
    aktif           INTEGER NOT NULL DEFAULT 1,
    olusturma       TEXT DEFAULT (datetime('now')),
    guncelleme      TEXT DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS siparisler (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    kullanici_id    INTEGER NOT NULL REFERENCES kullanicilar(id),
    adres_id        INTEGER REFERENCES adresler(id) ON DELETE SET NULL,
    durum           TEXT NOT NULL DEFAULT 'beklemede'
                      CHECK (durum IN ('beklemede','odendi','hazirlaniyor',
                                       'kargolandi','teslim_edildi','iptal')),
    toplam_tutar    REAL NOT NULL CHECK (toplam_tutar >= 0),
    olusturma       TEXT DEFAULT (datetime('now')),
    guncelleme      TEXT DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS siparis_kalemleri (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    siparis_id      INTEGER NOT NULL REFERENCES siparisler(id) ON DELETE CASCADE,
    urun_id         INTEGER NOT NULL REFERENCES urunler(id),
    miktar          INTEGER NOT NULL CHECK (miktar > 0),
    birim_fiyat     REAL NOT NULL CHECK (birim_fiyat >= 0),
    UNIQUE(siparis_id, urun_id)
);

CREATE TABLE IF NOT EXISTS odemeler (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    siparis_id      INTEGER NOT NULL REFERENCES siparisler(id),
    yontem          TEXT NOT NULL CHECK (yontem IN ('kredi_karti','havale','kapida_odeme')),
    tutar           REAL NOT NULL CHECK (tutar > 0),
    durum           TEXT NOT NULL DEFAULT 'beklemede'
                      CHECK (durum IN ('beklemede','basarili','basarisiz','iade')),
    islem_tarihi    TEXT DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS yorumlar (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    urun_id         INTEGER NOT NULL REFERENCES urunler(id) ON DELETE CASCADE,
    kullanici_id    INTEGER NOT NULL REFERENCES kullanicilar(id) ON DELETE CASCADE,
    puan            INTEGER NOT NULL CHECK (puan BETWEEN 1 AND 5),
    baslik          TEXT,
    icerik          TEXT,
    onaylandi       INTEGER NOT NULL DEFAULT 0,
    olusturma       TEXT DEFAULT (datetime('now')),
    UNIQUE(urun_id, kullanici_id)
);

SELECT 'SQLite schema hazir: ' || count(*) || ' tablo' FROM sqlite_master WHERE type='table';
