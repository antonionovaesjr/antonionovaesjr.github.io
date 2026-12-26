"use strict";
/* Verificador 100% client-side (1 passo):
 *  - 1 PDF assinado (LibreOffice / pyHanko / PAdES CMS) → verifica assinatura embutida direto
 *  - Arquivo + .sig (soltos juntos ou em sequência)     → verifica RSASSA-PKCS1-v1_5 + SHA-256
 * Nenhum arquivo deixa o navegador. Zero dependências externas. */
(function () {
  var PUBKEY_URL = "/pki/pubkey.pem";
  var FP_URL = "/pki/fingerprints.json";
  var state = { file: null, sig: null, lastStatus: null };
  var $ = function (id) { return document.getElementById(id); };

  function t(key) { return window.SiteI18n ? window.SiteI18n.t(key) : key; }
  function locale() { return window.SiteI18n ? window.SiteI18n.getLocale() : "pt-BR"; }
  function hex(buf) {
    return Array.from(new Uint8Array(buf)).map(function (b) { return b.toString(16).padStart(2, "0"); }).join("");
  }
  function eqBytes(a, b) {
    if (a.length !== b.length) return false;
    var d = 0;
    for (var i = 0; i < a.length; i++) d |= a[i] ^ b[i];
    return d === 0;
  }

  /* ---- Chave pública SPKI (suporta SHA-256 / SHA-384 / SHA-512) ---- */
  var derPromise = null;
  var keyCache = {};
  function pemToDer(pem) {
    var m = pem.match(/-----BEGIN PUBLIC KEY-----([\s\S]+?)-----END PUBLIC KEY-----/);
    if (!m) throw new Error("pubkey.pem inválido (SPKI esperado)");
    var bin = atob(m[1].replace(/\s+/g, ""));
    var out = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out.buffer;
  }
  function loadPubDer() {
    if (!derPromise) {
      derPromise = fetch(PUBKEY_URL, { cache: "no-cache", credentials: "omit" })
        .then(function (r) { if (!r.ok) throw new Error(PUBKEY_URL + " (HTTP " + r.status + ")"); return r.text(); })
        .then(function (pem) {
          var der = pemToDer(pem);
          return crypto.subtle.digest("SHA-256", der).then(function (d) { return { der: der, fp: hex(d) }; });
        });
      derPromise.catch(function () { derPromise = null; });
    }
    return derPromise;
  }
  async function getKey(hashAlg) {
    var alg = hashAlg || "SHA-256";
    var pub = await loadPubDer();
    if (!keyCache[alg]) {
      keyCache[alg] = await crypto.subtle.importKey(
        "spki", pub.der, { name: "RSASSA-PKCS1-v1_5", hash: alg }, false, ["verify"]
      );
    }
    return { key: keyCache[alg], fp: pub.fp };
  }

  /* ---- Mini parser ASN.1 DER para CMS / PKCS#7 (PDF PAdES) ---- */
  function readDer(bytes, offset) {
    if (offset >= bytes.length) throw new Error("ASN.1 truncado");
    var tag = bytes[offset];
    var pos = offset + 1;
    var len = bytes[pos++];
    if (len & 0x80) {
      var n = len & 0x7f;
      if (n === 0 || n > 4 || pos + n > bytes.length) throw new Error("ASN.1 tamanho inválido");
      len = 0;
      for (var i = 0; i < n; i++) len = (len << 8) | bytes[pos++];
    }
    if (pos + len > bytes.length) throw new Error("ASN.1 fora dos limites");
    return { tag: tag, start: offset, headerLen: pos - offset, valueStart: pos, len: len, end: pos + len };
  }
  function readChildren(bytes, node) {
    var out = [], p = node.valueStart;
    while (p < node.end) {
      var c = readDer(bytes, p);
      out.push(c);
      p = c.end;
    }
    return out;
  }
  function decodeOid(bytes, node) {
    var b = bytes.subarray(node.valueStart, node.end);
    if (!b.length) return "";
    var parts = [Math.floor(b[0] / 40), b[0] % 40];
    var v = 0;
    for (var i = 1; i < b.length; i++) {
      v = (v << 7) | (b[i] & 0x7f);
      if ((b[i] & 0x80) === 0) { parts.push(v); v = 0; }
    }
    return parts.join(".");
  }

  var DIGEST_OIDS = {
    "2.16.840.1.101.3.4.2.1": "SHA-256",
    "2.16.840.1.101.3.4.2.2": "SHA-384",
    "2.16.840.1.101.3.4.2.3": "SHA-512"
  };

  function hexToBytes(str) {
    var clean = str.replace(/\s+/g, "");
    if (clean.length % 2 !== 0) return null;
    var out = new Uint8Array(clean.length / 2);
    for (var i = 0; i < out.length; i++) out[i] = parseInt(clean.substr(i * 2, 2), 16);
    return out;
  }

  function extractPdfSignatures(pdfBytes) {
    var text = new TextDecoder("latin1").decode(pdfBytes);
    var re = /\/ByteRange\s*\[\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*\]/g;
    var m, list = [];
    while ((m = re.exec(text)) !== null) {
      var o1 = parseInt(m[1], 10), l1 = parseInt(m[2], 10);
      var o2 = parseInt(m[3], 10), l2 = parseInt(m[4], 10);
      if (o1 >= 0 && l1 > 0 && o2 > o1 + l1 && o2 + l2 <= pdfBytes.length) {
        var gap = new TextDecoder("latin1").decode(pdfBytes.subarray(o1 + l1, o2));
        var cm = gap.match(/<([0-9a-fA-F\s]+)>/);
        if (cm) {
          var cms = hexToBytes(cm[1]);
          if (cms && cms.length) list.push({ br: { o1: o1, l1: l1, o2: o2, l2: l2 }, cms: cms });
        }
      }
    }
    return list;
  }

  async function verifySinglePdfSig(pdfBytes, sigInfo) {
    var br = sigInfo.br;
    var signedRange = new Uint8Array(br.l1 + br.l2);
    signedRange.set(pdfBytes.subarray(br.o1, br.o1 + br.l1), 0);
    signedRange.set(pdfBytes.subarray(br.o2, br.o2 + br.l2), br.l1);

    var cms = sigInfo.cms;
    var ci = readDer(cms, 0);
    var ciKids = readChildren(cms, ci);
    if (ciKids.length < 2 || decodeOid(cms, ciKids[0]) !== "1.2.840.113549.1.7.2") return null;
    var sd = readDer(cms, ciKids[1].valueStart);
    var sdKids = readChildren(cms, sd);
    var signerInfos = readChildren(cms, sdKids[sdKids.length - 1]);
    if (!signerInfos.length) return null;

    var siKids = readChildren(cms, signerInfos[0]);
    var idx = 2;
    var digAlgNode = readChildren(cms, siKids[idx++])[0];
    var hashAlg = DIGEST_OIDS[decodeOid(cms, digAlgNode)];
    if (!hashAlg) return null;

    var signedAttrsNode = null;
    if (siKids[idx] && siKids[idx].tag === 0xa0) signedAttrsNode = siKids[idx++];
    idx++; // signatureAlgorithm
    var sigValNode = siKids[idx];
    if (!sigValNode || sigValNode.tag !== 0x04) return null;
    var sigBytes = cms.subarray(sigValNode.valueStart, sigValNode.end);

    var k = await getKey(hashAlg);
    var dataToVerify;
    if (signedAttrsNode) {
      var attrs = readChildren(cms, signedAttrsNode);
      var msgDigest = null;
      for (var i = 0; i < attrs.length; i++) {
        var ak = readChildren(cms, attrs[i]);
        if (ak.length >= 2 && decodeOid(cms, ak[0]) === "1.2.840.113549.1.9.4") {
          var valNode = readChildren(cms, ak[1])[0];
          msgDigest = cms.subarray(valNode.valueStart, valNode.end);
          break;
        }
      }
      if (!msgDigest) return null;
      var computed = new Uint8Array(await crypto.subtle.digest(hashAlg, signedRange));
      if (!eqBytes(computed, msgDigest)) return { valid: false, fp: k.fp, alg: hashAlg };
      dataToVerify = new Uint8Array(cms.subarray(signedAttrsNode.start, signedAttrsNode.end));
      dataToVerify[0] = 0x31;
    } else {
      dataToVerify = signedRange;
    }

    var sigOk = await crypto.subtle.verify({ name: "RSASSA-PKCS1-v1_5" }, k.key, sigBytes, dataToVerify);
    return { valid: Boolean(sigOk), fp: k.fp, alg: hashAlg, end: br.o2 + br.l2, coversAll: (br.o1 === 0 && br.o2 + br.l2 === pdfBytes.length) };
  }

  async function verifyPdfEmbedded(pdfBytes) {
    var sigs = extractPdfSignatures(pdfBytes);
    if (!sigs.length) return { hasSignature: false };

    var lastFp = "", lastAlg = "";
    for (var i = sigs.length - 1; i >= 0; i--) {
      try {
        var r = await verifySinglePdfSig(pdfBytes, sigs[i]);
        if (!r) continue;
        lastFp = r.fp; lastAlg = r.alg;
        if (r.valid) {
          if (r.coversAll) {
            return { hasSignature: true, valid: true, cosigned: false, totalSigs: sigs.length, rev: i + 1, fp: r.fp, alg: r.alg };
          }
          // Se não cobre até o fim do arquivo, só aceita como co-assinatura válida
          // se houver uma assinatura posterior cobrindo até o final do PDF.
          var laterCoversEnd = sigs.some(function (s, j) {
            return j > i && s.br.o1 === 0 && s.br.o2 + s.br.l2 === pdfBytes.length;
          });
          if (laterCoversEnd) {
            return { hasSignature: true, valid: true, cosigned: true, totalSigs: sigs.length, rev: i + 1, fp: r.fp, alg: r.alg };
          }
          return { hasSignature: true, valid: false, partial: true, fp: r.fp, alg: r.alg };
        }
      } catch (_) {}
    }
    return { hasSignature: true, valid: false, fp: lastFp, alg: lastAlg };
  }

  /* ---- UI ---- */
  function setStatus(kind, keyOrText, isRaw) {
    var s = $("status");
    s.hidden = false;
    s.className = "status " + (kind || "");
    s.textContent = isRaw ? keyOrText : t(keyOrText);
    state.lastStatus = { kind: kind, keyOrText: keyOrText, isRaw: Boolean(isRaw) };
  }

  function updateSummary() {
    var el = $("drop-summary");
    if (!state.file && !state.sig) {
      el.setAttribute("data-i18n", "pki.drop.hint1");
      el.textContent = t("pki.drop.hint1");
      $("drop-zone").classList.remove("ok");
      return;
    }
    el.removeAttribute("data-i18n");
    var parts = [];
    if (state.file) parts.push(state.file.name + " (" + state.file.size.toLocaleString(locale()) + " " + t("js.bytes") + ")");
    if (state.sig) parts.push(state.sig.name);
    el.textContent = parts.join("  +  ");
    $("drop-zone").classList.add("ok");
  }

  async function runVerification() {
    if (!state.file) return;
    setStatus("", "js.verifying");
    try {
      var dataBuf = await state.file.arrayBuffer();
      var dataBytes = new Uint8Array(dataBuf);
      var digest = await crypto.subtle.digest("SHA-256", dataBuf);
      $("out-hash").textContent = hex(digest);
      $("out-size").textContent = dataBuf.byteLength.toLocaleString(locale()) + " " + t("js.bytes");
      $("details").hidden = false;

      // Caso 1: arquivo + .sig fornecidos → verifica assinatura destacada .sig
      if (state.sig) {
        var sigBuf = await state.sig.arrayBuffer();
        var k = await getKey("SHA-256");
        $("out-key").textContent = "SPKI SHA-256 " + k.fp;
        var ok = await crypto.subtle.verify({ name: "RSASSA-PKCS1-v1_5" }, k.key, sigBuf, dataBuf);
        setStatus(ok ? "valid" : "invalid", ok ? "js.valid" : "js.invalid");
        return;
      }

      // Caso 2: 1 único PDF → verifica assinatura PAdES/CMS embutida (1 passo!)
      var isPdf = /\.pdf$/i.test(state.file.name) ||
        (dataBytes.length >= 4 && dataBytes[0] === 0x25 && dataBytes[1] === 0x50 && dataBytes[2] === 0x44 && dataBytes[3] === 0x46);
      if (isPdf) {
        var res = await verifyPdfEmbedded(dataBytes);
        if (res.hasSignature) {
          $("out-key").textContent = res.fp ? ("SPKI SHA-256 " + res.fp + " (PDF PAdES · " + res.alg + ")") : "—";
          if (res.valid) setStatus("valid", res.cosigned ? "js.valid.pdf.cosigned" : "js.valid.pdf");
          else setStatus("invalid", "js.invalid");
          return;
        }
        setStatus("invalid", "js.pdf.nosig");
        return;
      }

      // Caso 3: outro arquivo sem .sig → avisa que precisa soltar também o .sig
      setStatus("", "js.need.sig");
    } catch (err) {
      setStatus("invalid", t("js.err") + (err && err.message ? err.message : String(err)), true);
    }
  }

  function handleFiles(fileList) {
    var files = Array.from(fileList || []);
    if (!files.length) return;
    for (var i = 0; i < files.length; i++) {
      var f = files[i];
      if (/\.sig$/i.test(f.name)) state.sig = f;
      else {
        // Se selecionou um novo PDF sozinho, limpa eventual .sig anterior
        if (files.length === 1 && /\.pdf$/i.test(f.name)) state.sig = null;
        state.file = f;
      }
    }
    updateSummary();
    if (state.file) runVerification();
    else if (state.sig) setStatus("", "js.need.file");
  }

  function reset() {
    state.file = state.sig = state.lastStatus = null;
    $("in-files").value = "";
    $("status").hidden = true;
    $("details").hidden = true;
    updateSummary();
  }

  var fpData = {};
  function loadFingerprints() {
    fetch(FP_URL, { cache: "no-cache", credentials: "omit" })
      .then(function (r) { return r.ok ? r.json() : {}; })
      .then(function (fp) {
        fpData = fp || {};
        document.querySelectorAll("[data-fp]").forEach(function (el) {
          var k = el.getAttribute("data-fp");
          var v = fpData[k];
          if (typeof v === "string" && v) {
            el.textContent = v;
            var btn = document.querySelector('[data-copy="' + k + '"]');
            if (btn) btn.hidden = false;
          }
        });
      })
      .catch(function () {});
  }

  document.querySelectorAll("[data-copy]").forEach(function (btn) {
    btn.addEventListener("click", function () {
      var k = btn.getAttribute("data-copy");
      var v = fpData[k];
      if (!v || !navigator.clipboard) return;
      navigator.clipboard.writeText(v).then(function () {
        btn.textContent = t("pki.copied");
        setTimeout(function () { btn.textContent = t("pki.copy"); }, 1500);
      }).catch(function () {});
    });
  });

  document.addEventListener("langchange", function () {
    updateSummary();
    if (state.lastStatus && !state.lastStatus.isRaw) {
      $("status").textContent = t(state.lastStatus.keyOrText);
    }
  });

  if (!window.crypto || !crypto.subtle) {
    setStatus("invalid", "js.nocrypto");
    return;
  }

  var zone = $("drop-zone");
  var input = $("in-files");
  input.addEventListener("change", function () { handleFiles(input.files); });
  ["dragenter", "dragover"].forEach(function (ev) {
    zone.addEventListener(ev, function (e) { e.preventDefault(); zone.classList.add("over"); });
  });
  ["dragleave", "drop"].forEach(function (ev) {
    zone.addEventListener(ev, function (e) { e.preventDefault(); zone.classList.remove("over"); });
  });
  zone.addEventListener("drop", function (e) { handleFiles(e.dataTransfer.files); });
  window.addEventListener("dragover", function (e) { e.preventDefault(); });
  window.addEventListener("drop", function (e) { e.preventDefault(); });
  $("btn-reset").addEventListener("click", reset);
  loadFingerprints();
})();
