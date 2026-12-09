import Testing
@testable import WisperKitCore

@Suite struct VoiceCommandsTests {
    func run(_ s: String) -> String { VoiceCommands.apply(s).text }

    @Test func plainTextIsUnchanged() {
        #expect(run("Bonjour, je lance le scan.") == "Bonjour, je lance le scan.")
    }

    @Test func newLineAndParagraph() {
        #expect(run("Bonjour. Nouvelle ligne. Comment vas-tu ?") == "Bonjour.\nComment vas-tu ?")
        #expect(run("Salut, nouvelle ligne merci") == "Salut\nMerci")
        #expect(run("Titre nouveau paragraphe le corps") == "Titre\n\nLe corps")
        #expect(run("Hello new line world") == "Hello\nWorld")
    }

    @Test func punctuationAnywhere() {
        #expect(run("bonjour virgule ça va point d'interrogation") == "bonjour, ça va?")
        #expect(run("Bonjour, virgule, ça va") == "Bonjour, ça va")
        #expect(run("hello comma world exclamation mark") == "hello, world!")
        #expect(run("wait question mark then go") == "wait? Then go")
    }

    @Test func pointOnlyAtTheEnd() {
        #expect(run("Le point clé est là") == "Le point clé est là")
        #expect(run("C'est fini point") == "C'est fini.")
        #expect(run("C'est fini point. Nouvelle ligne la suite") == "C'est fini.\nLa suite")
        #expect(run("The trial period ends today") == "The trial period ends today")
        #expect(run("It ends today period") == "It ends today.")
        #expect(run("Voici deux points") == "Voici:")
        #expect(run("Il a deux points d'avance") == "Il a deux points d'avance")
    }

    @Test func deleteThatDropsWhatCameBefore() {
        #expect(VoiceCommands.apply("Bonjour Paul, supprime ça. Bonjour Pierre") == .init(text: "Bonjour Pierre", undoPrevious: false))
        #expect(VoiceCommands.apply("Une phrase ratée scratch that") == .init(text: "", undoPrevious: false))
    }

    @Test func deleteThatAloneUndoesPrevious() {
        #expect(VoiceCommands.apply("Supprime ça.") == .init(text: "", undoPrevious: true))
        #expect(VoiceCommands.apply("delete that") == .init(text: "", undoPrevious: true))
    }

    @Test func caseInsensitive() {
        #expect(run("Bonjour NOUVELLE LIGNE fin") == "Bonjour\nFin")
    }
}
