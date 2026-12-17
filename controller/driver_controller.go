package controller

import (
	"net/http"
	"strconv"
	"strings"

	"f1-api-go/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

type DriverController struct {
	driverService            *services.DriverService
	driverRaceResultsService *services.DriverRaceResultsService
}

func NewDriverController(driverService *services.DriverService, driverRaceResultsService *services.DriverRaceResultsService) *DriverController {
	return &DriverController{
		driverService:            driverService,
		driverRaceResultsService: driverRaceResultsService,
	}
}

func (d *DriverController) GetDriverByID(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		SendError(c, http.StatusBadRequest, "Invalid driver UUID format")
		return
	}

	driver, err := d.driverService.GetDriverByID(c.Request.Context(), id)
	if err != nil {
		SendServiceError(c, err)
		return
	}

	c.JSON(http.StatusOK, driver)
}

func (d *DriverController) GetDriverByLastName(c *gin.Context) {
	lastName := c.Param("lastName")
	driver, err := d.driverService.GetDriversByLastName(c.Request.Context(), lastName)
	if err != nil {
		SendServiceError(c, err)
		return
	}

	c.JSON(http.StatusOK, driver)
}

func (d *DriverController) GetDriverCareerHistory(c *gin.Context) {
	name := c.Param("name")
	history, err := d.driverService.GetDriverCareerHistory(c.Request.Context(), name)
	if err != nil {
		SendServiceError(c, err)
		return
	}

	SendListResponse(c, history)
}

func (d *DriverController) GetDriverRaceResults(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		SendError(c, http.StatusBadRequest, "Invalid driver UUID format")
		return
	}

	season := c.Query("season")
	if season != "" && !RequireSeason(c, season) {
		return
	}

	results, err := d.driverRaceResultsService.GetDriverRaceResults(c.Request.Context(), id, season)
	if err != nil {
		SendServiceError(c, err)
		return
	}

	c.JSON(http.StatusOK, results)
}

func (d *DriverController) GetDriversBySeason(c *gin.Context) {
	season := c.Param("season")
	if !RequireSeason(c, season) {
		return
	}

	drivers, err := d.driverService.GetDriversBySeason(c.Request.Context(), season)
	if err != nil {
		SendServiceError(c, err)
		return
	}

	SendListResponse(c, drivers)
}

func (d *DriverController) GetDriverByPermanentNumber(c *gin.Context) {
	permNumStr := c.Query("permanentNumber")
	if permNumStr == "" {
		SendError(c, http.StatusBadRequest, "Permanent number is required")
		return
	}

	// strconv.Atoi rejects input like "12abc"; fmt.Sscanf("%d") accepted it as 12.
	permNum, err := strconv.Atoi(permNumStr)
	if err != nil {
		SendError(c, http.StatusBadRequest, "Invalid permanent number format")
		return
	}

	drivers, err := d.driverService.GetDriversByPermanentNumber(c.Request.Context(), permNum)
	if err != nil {
		SendServiceError(c, err)
		return
	}
	if len(drivers) == 0 {
		SendError(c, http.StatusNotFound, "Driver not found")
		return
	}

	c.JSON(http.StatusOK, drivers[0])
}

func (d *DriverController) GetAllDrivers(c *gin.Context) {
	query := strings.TrimSpace(c.Query("q"))
	if query == "" {
		query = strings.TrimSpace(c.Query("search"))
	}

	if query != "" {
		drivers, err := d.driverService.SearchDrivers(c.Request.Context(), query)
		if err != nil {
			SendServiceError(c, err)
			return
		}
		SendListResponse(c, drivers)
		return
	}

	drivers, err := d.driverService.GetAllDrivers(c.Request.Context())
	if err != nil {
		SendServiceError(c, err)
		return
	}

	SendListResponse(c, drivers)
}
