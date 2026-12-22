import Foundation
import Testing

@Test
func normalizationKeepsPunctuationCaseDigitsAndUnmarkedHyphens() {
    let reference = "Café. Weather-worn oars, 4 millimeters."
    let result = WordScore.compare(
        reference, "Cafe\u{301}.\n Weather-worn oars,\u{2003}4 milli-\nmeters.", wraps: [4: "milli-meters."])
    #expect(result == WordScore(count: 5, errors: 0))
    #expect(WordScore.compare(reference, "café. Weatherworn oars 3 milli-meters.").errors == 5)
    #expect(WordScore.compare("fi fi", "ﬁ fi").errors == 1)
    #expect(
        WordScore.compare("westward west-ward", "west-ward west-ward", wraps: [0: "west-ward"]).errors == 0)
}

@Test
func wordDistanceChargesInsertionDeletionAndSubstitutionOncePerWord() {
    #expect(WordScore.compare("a b c d", "d a b c").errors == 2)
    #expect(WordScore.compare("one two", "one extra two").errors == 1)
    #expect(WordScore.compare("one two", "two").errors == 1)
    #expect(WordScore.compare("one two", "two one").errors == 2)
    #expect(WordScore.compare("one two", "").errors == 2)
    #expect(!WordScore.compare("", "").meetsThreshold)
    let paragraph = String(repeating: "word ", count: 99)
    #expect(WordScore.compare(paragraph + "next", paragraph).meetsThreshold)
    #expect(!WordScore.compare(paragraph, paragraph + "extra").meetsThreshold)
}
