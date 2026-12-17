//go:build ignore

package main

import (
	"flag"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
)

type step struct {
	label string
	mode  string
}

// Teams and drivers are scraped from the *current* F1.com pages, so they only
// need to run once, not once per season.
var referenceSteps = []step{
	{"Scraping Teams...", "scraper-driver-team"},
	{"Scraping Drivers...", "scraper-driver"},
}

// These run once per season, in this order.
var seasonSteps = []step{
	{"Scraping Races...", "scraper-race"},
	{"Scraping Standings...", "scraper-standing"},
	{"Scraping Race Results...", "scraper-race-result"},
}

func runStep(bin, year, mode string) error {
	cmd := exec.Command(bin)
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	cmd.Env = append(os.Environ(),
		"RUN_YEAR="+year,
		"RUN_MODE="+mode,
		"BACKFILL=true",
	)
	return cmd.Run()
}

func main() {
	year := flag.String("year", "", "Single season to backfill (e.g. 2021)")
	from := flag.Int("from", 0, "First season of a range (e.g. 2010)")
	to := flag.Int("to", 0, "Last season of a range (default: same as -from)")
	skipReference := flag.Bool("skip-reference", false, "Skip the teams/drivers steps (they only need to run once)")
	flag.Parse()

	first, last := *from, *to
	if *year != "" {
		y, err := strconv.Atoi(strings.TrimSpace(*year))
		if err != nil {
			log.Fatalf("Invalid -year %q: %v", *year, err)
		}
		first, last = y, y
	}
	if first == 0 {
		log.Fatal("Provide -year=2021, or a range with -from=2010 -to=2017")
	}
	if last == 0 {
		last = first
	}
	if first < 1950 || last < first {
		log.Fatalf("Invalid range %d-%d (F1 results start in 1950, and -to must not be before -from)", first, last)
	}

	// Build once instead of running `go run` for every step.
	bin := filepath.Join(os.TempDir(), "f1-backfill")
	if runtime.GOOS == "windows" {
		bin += ".exe"
	}
	fmt.Println("Building scraper binary...")
	build := exec.Command("go", "build", "-o", bin, "main.go")
	build.Stdout = os.Stdout
	build.Stderr = os.Stderr
	if err := build.Run(); err != nil {
		log.Fatalf("Build failed (run this from the repository root): %v", err)
	}
	defer os.Remove(bin)

	if !*skipReference {
		for _, st := range referenceSteps {
			fmt.Println(st.label)
			if err := runStep(bin, strconv.Itoa(first), st.mode); err != nil {
				os.Remove(bin)
				log.Fatalf("Backfill aborted at %s (%s): %v", st.label, st.mode, err)
			}
		}
	}

	var failed []string
	for y := first; y <= last; y++ {
		ys := strconv.Itoa(y)
		fmt.Printf("\n=== Season %s ===\n", ys)

		for i, st := range seasonSteps {
			fmt.Printf("%d. %s\n", i+1, st.label)
			if err := runStep(bin, ys, st.mode); err != nil {
				fmt.Printf("Season %s stopped at %s (%s): %v\n", ys, st.label, st.mode, err)
				failed = append(failed, fmt.Sprintf("%s (%s)", ys, st.mode))
				break // later steps depend on this one; carry on with the next season
			}
		}
	}

	fmt.Println()
	if len(failed) > 0 {
		os.Remove(bin)
		fmt.Printf("Backfill finished with %d failed season(s): %s\n", len(failed), strings.Join(failed, ", "))
		os.Exit(1)
	}
	if first == last {
		fmt.Printf("Backfill for %d completed successfully!\n", first)
	} else {
		fmt.Printf("Backfill for %d-%d completed successfully!\n", first, last)
	}
}
