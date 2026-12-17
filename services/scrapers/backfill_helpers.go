package scrapers

import (
	"os"
	"strings"

	"f1-api-go/internal/models"
)

// isBackfillRun reports whether this process was started by the backfill
// (BACKFILL=true). Scheduled runs never set it, so anything gated on this
// leaves the normal scrapers' behaviour unchanged.
func isBackfillRun() bool {
	return os.Getenv("BACKFILL") == "true"
}

// surnameMatches reports whether a stored driver plausibly is the person with
// this scraped surname. F1.com driver codes are not unique (Hartley and
// Haryanto are both "HAR"), so a code match alone can pick the wrong person.
//
// A driver whose stored surname is empty or just the code is a placeholder
// created from a bare code and is accepted. Multi-word first names make the
// scraped "surname" longer than the stored one ("Kimi Antonelli" vs
// "Antonelli"), so a match on the trailing words counts too.
func surnameMatches(d *models.Driver, scrapedLast string) bool {
	if d == nil {
		return false
	}
	stored := strings.TrimSpace(d.Lastname)
	if stored == "" || strings.EqualFold(stored, d.DriverCode) {
		return true
	}
	a := normalizeText(stored)
	b := normalizeText(scrapedLast)
	if a == "" || b == "" {
		return true
	}
	return a == b ||
		strings.HasSuffix(" "+a, " "+b) ||
		strings.HasSuffix(" "+b, " "+a)
}
