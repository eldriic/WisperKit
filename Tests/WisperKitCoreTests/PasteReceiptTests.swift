import Testing
@testable import WisperKitCore

/// Règle de restauration du presse-papiers après collage (même cas que PasteReceiptTests.cs sous Windows).
struct PasteReceiptTests {
    @Test func attendTantQueRienNEstLu() {
        var r = PasteReceipt(publishedAt: 0)
        r.injected(at: 0.05)
        #expect(r.evaluate(now: 2) == .keepWaiting)
    }

    @Test func restaureApresLeCalmeQuiSuitLaLecture() {
        var r = PasteReceipt(publishedAt: 0)
        r.injected(at: 0.05)
        r.received(at: 1.5)
        #expect(r.evaluate(now: 1.6) == .keepWaiting)
        #expect(r.evaluate(now: 1.71) == .finish(restore: true))
    }

    @Test func uneNouvelleLectureRelanceLeCalme() {
        var r = PasteReceipt(publishedAt: 0)
        r.injected(at: 0.05)
        r.received(at: 1.0)
        r.received(at: 1.15)
        #expect(r.evaluate(now: 1.25) == .keepWaiting)
        #expect(r.evaluate(now: 1.36) == .finish(restore: true))
    }

    @Test func ignoreLesLecturesAvantLeRaccourci() {
        var r = PasteReceipt(publishedAt: 0)
        r.received(at: 0.01) // gestionnaire de presse-papiers
        r.injected(at: 0.05)
        #expect(!r.wasRead)
        #expect(r.evaluate(now: 1) == .keepWaiting)
    }

    @Test func restaureQuandMemeApresLeDelaiMaximal() {
        var r = PasteReceipt(publishedAt: 0)
        r.injected(at: 0.05)
        #expect(r.evaluate(now: PasteReceipt.timeout - 0.01) == .keepWaiting)
        #expect(r.evaluate(now: PasteReceipt.timeout) == .finish(restore: true))
    }

    @Test func raccourciNonEnvoyeRestaureVite() {
        var r = PasteReceipt(publishedAt: 0)
        r.injected(at: 0.05, succeeded: false)
        #expect(r.evaluate(now: 0.3) == .keepWaiting)
        #expect(r.evaluate(now: 0.6) == .finish(restore: true))
    }

    @Test func nouvelleCopieDeLUtilisateurGagne() {
        var r = PasteReceipt(publishedAt: 0)
        r.injected(at: 0.05)
        r.received(at: 0.5)
        r.lostOwnership()
        #expect(r.evaluate(now: 5) == .finish(restore: false))
    }
}

import AppKit

/// Promesse AppKit réelle, sur un presse-papiers privé (le presse-papiers général n'est pas touché).
@MainActor
struct PastePromiseTests {
    @Test func lectureFournitLeTexteEtDonneUnAccuse() {
        let pb = NSPasteboard(name: NSPasteboard.Name("WisperKitTests-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let promise = PastePromise(text: "Bonjour KQL")
        promise.publish(to: pb)
        #expect(pb.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) == true)
        promise.receipt.injected(at: PastePromise.now)
        #expect(!promise.receipt.wasRead)
        #expect(pb.string(forType: .string) == "Bonjour KQL")
        #expect(promise.receipt.wasRead)
    }
}
