package scrapers

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"strconv"
	"strings"
	"time"

	"github.com/PuerkitoBio/goquery"
)

// FirstCalendarYear is the first season that has a /en/racing/{year} schedule
// page on F1.com. Earlier seasons only exist in the results archive.
const FirstCalendarYear = 2018

// HistoricalRaceService creates the races of a season from the F1.com results
// archive (/en/results/{year}/races) instead of the schedule page. It is only
// used by the backfill (BACKFILL=true, season before FirstCalendarYear); the
// normal scheduled race scraper does not use it.
//
// What differs from ScrapedRaceService:
//   - the archive has one date per race (the race day), so start = end = race day;
//   - the archive only has the country/place ("Great Britain"), not the official
//     sponsor name, and race names must be unique in the database. Names are
//     therefore generated as "<year> <Place> Grand Prix", e.g. "1950 Great Britain Grand Prix".
type HistoricalRaceService struct {
	baseUrl              string
	raceService          *ScrapedRaceService
	raceStatusRepository RaceStatusRepository
	txManager            TransactionManager
	fetcher              *pageFetcher
	logger               *slog.Logger
}

func NewHistoricalRaceService(
	seasonRepo SeasonRepository,
	raceRepo RaceRepository,
	statusRepo RaceStatusRepository,
	raceSeasonRepo RaceSeasonRepository,
	txManager TransactionManager,
	logger *slog.Logger,
) *HistoricalRaceService {
	if logger == nil {
		logger = slog.Default()
	}
	return &HistoricalRaceService{
		baseUrl:              "https://www.formula1.com",
		raceService:          NewScrapedRaceService("", seasonRepo, raceRepo, statusRepo, raceSeasonRepo, txManager, logger),
		raceStatusRepository: statusRepo,
		txManager:            txManager,
		fetcher:              newPageFetcher(15*time.Second, logger),
		logger:               logger,
	}
}

// labelFromSlug turns a URL slug into a readable place name:
// "great-britain" -> "Great Britain". Slugs are used instead of the link text
// because the link text may also contain the flag's alt text.
func labelFromSlug(slug string) string {
	words := strings.Split(slug, "-")
	for i, w := range words {
		if w != "" {
			words[i] = strings.ToUpper(w[:1]) + w[1:]
		}
	}
	return strings.Join(words, " ")
}

func (s *HistoricalRaceService) ScrapeHistoricalRaces(ctx context.Context, year string) ([]*Race, error) {
	year = strings.TrimSpace(year)
	yearInt, err := strconv.Atoi(year)
	if err != nil {
		return nil, fmt.Errorf("invalid season year %q: %w", year, err)
	}

	url := fmt.Sprintf("%s/en/results/%s/races", s.baseUrl, year)
	s.logger.Info("Starting historical race scrape", slog.String("year", year), slog.String("url", url))

	doc, err := s.fetcher.fetchDocument(ctx, url)
	if err != nil {
		return nil, err
	}

	var races []*Race
	seen := make(map[string]int)
	skipped := 0

	doc.Find("table tbody tr").Each(func(i int, row *goquery.Selection) {
		cells := row.Find("td")
		if cells.Length() < 2 {
			return
		}

		href, ok := cells.Eq(0).Find("a").First().Attr("href")
		if !ok {
			skipped++
			return
		}
		m := raceResultUrlPattern.FindStringSubmatch(href)
		if len(m) < 2 {
			skipped++
			s.logger.Warn("Skipping row: unexpected race link", slog.String("href", href))
			return
		}
		label := labelFromSlug(m[1])

		dateText := strings.TrimSpace(cells.Eq(1).Text())
		day, ok := parseIndexDate(dateText, yearInt)
		if !ok {
			skipped++
			s.logger.Warn("Skipping row: could not parse race date",
				slog.String("race", label), slog.String("date", dateText))
			return
		}

		name := fmt.Sprintf("%s %s Grand Prix", year, label)
		seen[name]++
		if seen[name] > 1 {
			// Same place twice in one season: keep names unique by adding the date.
			name = fmt.Sprintf("%s (%s)", name, day.Format("2 Jan"))
		}

		races = append(races, &Race{
			Name:          name,
			Country:       label,
			RaceStartDate: day,
			RaceEndDate:   day,
		})
	})

	if len(races) == 0 {
		return nil, fmt.Errorf("no races parsed from %s (%d rows skipped) - page layout may have changed", url, skipped)
	}

	s.logger.Info("Historical race scrape completed",
		slog.String("year", year), slog.Int("parsed", len(races)), slog.Int("skipped", skipped))
	return races, nil
}

func (s *HistoricalRaceService) UpdateRacesFromResultsIndex(ctx context.Context, year string) error {
	year = strings.TrimSpace(year)

	scraped, err := s.ScrapeHistoricalRaces(ctx, year)
	if err != nil {
		return err
	}

	var season *Season
	err = s.txManager.WithTx(ctx, func(txCtx context.Context) error {
		var txErr error
		season, txErr = s.raceService.GetOrCreateSeason(txCtx, year)
		return txErr
	})
	if err != nil {
		return err
	}

	// Races start as SCHEDULED; the race-result scraper flips past ones to COMPLETED.
	scheduled, err := s.raceStatusRepository.FindByName(ctx, "SCHEDULED")
	if err != nil {
		return fmt.Errorf("looking up RaceStatus 'SCHEDULED' failed: %w", err)
	}
	if scheduled == nil {
		return errors.New("RaceStatus 'SCHEDULED' not found")
	}

	var errs []error
	for _, race := range scraped {
		err := s.txManager.WithTx(ctx, func(txCtx context.Context) error {
			return s.raceService.ProcessSingleRace(txCtx, race, season, scheduled)
		})
		if err != nil {
			s.logger.Error("Failed to process historical race",
				slog.String("name", race.Name), slog.String("year", year), slog.String("error", err.Error()))
			errs = append(errs, fmt.Errorf("race %q: %w", race.Name, err))
		}
	}

	return errors.Join(errs...)
}
