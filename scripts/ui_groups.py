"""Local native groups and the complete Ordinary inventory share this allowlist."""
AUDITS = {
    "LibraryTests/testLibraryAndContinueReadingAccessibility",
    "LinkEntryTests/testAddressPanelAccessibility",
    "WelcomeTests/testWelcomeAccessibility",
    "WelcomeTests/testWelcomeAccessibilityWhileHoveringOpen",
}


CLASSES = {
    "reader": {"LocalReadingTests", "FileEventTests", "WelcomeTests"},
    "library": {"LibraryTests", "BookmarkTests", "RememberedReadingTests", "ForgetFileTests"},
    "links": {"LinkEntryTests", "LocalUpdateTests"},
}
GROUPS = set(CLASSES) | {"accessibility", "all"}


def select(cases, selection):
    if selection.endswith("Tests"):
        return {case for case in cases if case.startswith(selection + "/")}
    groups = set(selection.split(",")) if selection else {"all"}
    if not groups <= GROUPS:
        raise SystemExit("Unknown UI group")
    if "all" in groups:
        required = {"FixtureTests", "PixelTests"}.union(*CLASSES.values())
        if not required <= {case.split("/")[0] for case in cases - AUDITS}:
            raise SystemExit("Incomplete full Ordinary plan")
        return cases
    chosen = set()
    for group in groups:
        if group == "accessibility":
            chosen.update(AUDITS)
            continue
        for name in CLASSES[group]:
            members = {case for case in cases if case.startswith(name + "/")}
            if not members - AUDITS:
                raise SystemExit("Missing ordinary UI class")
            chosen.update(members - AUDITS if group == "reader" else members)
    return chosen
