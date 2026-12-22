-- ============================================================
-- SQL EĞİTİM SEED ŞEMASI — MySQL 8.4 LTS
-- [MySQL] Farklar etiketli — CMP sub-modüllerinde karşılaştırılır
-- ============================================================

CREATE DATABASE IF NOT EXISTS sql_egitim
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;

USE sql_egitim;

SET FOREIGN_KEY_CHECKS = 0;
DROP TABLE IF EXISTS yorumlar, odemeler, siparis_kalemleri,
                     siparisler, adresler, urunler,
                     kullanicilar, kategoriler;
SET FOREIGN_KEY_CHECKS = 1;

CREATE TABLE kategoriler (
    id        INT NOT NULL AUTO_INCREMENT PRIMARY KEY,  -- [MySQL] SERIAL → INT AUTO_INCREMENT
    ad        VARCHAR(100) NOT NULL,
    ust_id    INT DEFAULT NULL,
    olusturma DATETIME DEFAULT CURRENT_TIMESTAMP,       -- [MySQL] TIMESTAMPTZ → DATETIME
    FOREIGN KEY (ust_id) REFERENCES kategoriler(id) ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE kullanicilar (
    id            INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    email         VARCHAR(255) UNIQUE NOT NULL,
    isim          VARCHAR(100) NOT NULL,
    soyisim       VARCHAR(100) NOT NULL,
    sifre_hash    CHAR(64) NOT NULL,
    rol           ENUM('musteri','admin','satici') NOT NULL DEFAULT 'musteri',  -- [MySQL] CHECK → ENUM
    aktif         TINYINT(1) NOT NULL DEFAULT 1,        -- [MySQL] BOOLEAN → TINYINT(1)
    kayit_tarihi  DATETIME DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

CREATE TABLE adresler (
    id              INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    kullanici_id    INT NOT NULL,
    baslik          VARCHAR(50) NOT NULL,
    sokak           VARCHAR(255) NOT NULL,
    sehir           VARCHAR(100) NOT NULL,
    posta_kodu      VARCHAR(10),
    ulke            VARCHAR(50) NOT NULL DEFAULT 'Türkiye',
    varsayilan      TINYINT(1) NOT NULL DEFAULT 0,
    FOREIGN KEY (kullanici_id) REFERENCES kullanicilar(id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE urunler (
    id              INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    kategori_id     INT DEFAULT NULL,
    satici_id       INT DEFAULT NULL,
    ad              VARCHAR(255) NOT NULL,
    aciklama        TEXT,
    fiyat           DECIMAL(10,2) NOT NULL CHECK (fiyat >= 0),
    stok_adedi      INT NOT NULL DEFAULT 0 CHECK (stok_adedi >= 0),
    aktif           TINYINT(1) NOT NULL DEFAULT 1,
    olusturma       DATETIME DEFAULT CURRENT_TIMESTAMP,
    guncelleme      DATETIME DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,  -- [MySQL] özelliği
    FOREIGN KEY (kategori_id) REFERENCES kategoriler(id) ON DELETE SET NULL,
    FOREIGN KEY (satici_id) REFERENCES kullanicilar(id) ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE siparisler (
    id              INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    kullanici_id    INT NOT NULL,
    adres_id        INT DEFAULT NULL,
    durum           ENUM('beklemede','odendi','hazirlaniyor',
                         'kargolandi','teslim_edildi','iptal') NOT NULL DEFAULT 'beklemede',
    toplam_tutar    DECIMAL(12,2) NOT NULL CHECK (toplam_tutar >= 0),
    olusturma       DATETIME DEFAULT CURRENT_TIMESTAMP,
    guncelleme      DATETIME DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    FOREIGN KEY (kullanici_id) REFERENCES kullanicilar(id),
    FOREIGN KEY (adres_id) REFERENCES adresler(id) ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE siparis_kalemleri (
    id              INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    siparis_id      INT NOT NULL,
    urun_id         INT NOT NULL,
    miktar          INT NOT NULL CHECK (miktar > 0),
    birim_fiyat     DECIMAL(10,2) NOT NULL CHECK (birim_fiyat >= 0),
    UNIQUE KEY uk_siparis_urun (siparis_id, urun_id),
    FOREIGN KEY (siparis_id) REFERENCES siparisler(id) ON DELETE CASCADE,
    FOREIGN KEY (urun_id) REFERENCES urunler(id)
) ENGINE=InnoDB;

CREATE TABLE odemeler (
    id              INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    siparis_id      INT NOT NULL,
    yontem          ENUM('kredi_karti','havale','kapida_odeme') NOT NULL,
    tutar           DECIMAL(12,2) NOT NULL CHECK (tutar > 0),
    durum           ENUM('beklemede','basarili','basarisiz','iade') NOT NULL DEFAULT 'beklemede',
    islem_tarihi    DATETIME DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (siparis_id) REFERENCES siparisler(id)
) ENGINE=InnoDB;

CREATE TABLE yorumlar (
    id              INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    urun_id         INT NOT NULL,
    kullanici_id    INT NOT NULL,
    puan            TINYINT NOT NULL CHECK (puan BETWEEN 1 AND 5),
    baslik          VARCHAR(200),
    icerik          TEXT,
    onaylandi       TINYINT(1) NOT NULL DEFAULT 0,
    olusturma       DATETIME DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uk_urun_kullanici (urun_id, kullanici_id),
    FOREIGN KEY (urun_id) REFERENCES urunler(id) ON DELETE CASCADE,
    FOREIGN KEY (kullanici_id) REFERENCES kullanicilar(id) ON DELETE CASCADE
) ENGINE=InnoDB;

SELECT 'MySQL schema hazir' AS durum;
