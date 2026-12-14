# This file houses definitions for defining Mox mocks.

# External
Mox.defmock(AwsClient.Mock, for: AwsClient.Behaviour)
Mox.defmock(GTFSRouteBranching.Mock, for: GTFSRouteBranching.Behaviour)
Mox.defmock(Req.Mock, for: Req.Behaviour)
Mox.defmock(Dotcom.SearchService.Mock, for: Dotcom.SearchService)

# Internal
Mox.defmock(CMS.Api.Mock, for: CMS.Api.Behaviour)
Mox.defmock(Dotcom.Alerts.AffectedStops.Mock, for: Dotcom.Alerts.AffectedStops.Behaviour)
Mox.defmock(Dotcom.Alerts.EndpointStops.Mock, for: Dotcom.Alerts.EndpointStops.Behaviour)
Mox.defmock(Dotcom.Redis.Mock, for: Dotcom.Redis.Behaviour)
Mox.defmock(Dotcom.Redix.Mock, for: Dotcom.Redix.Behaviour)
Mox.defmock(Dotcom.Redix.PubSub.Mock, for: Dotcom.Redix.PubSub.Behaviour)
Mox.defmock(Dotcom.Utils.DateTime.Mock, for: Dotcom.Utils.DateTime.Behaviour)
Mox.defmock(LocationService.Mock, for: LocationService.Behaviour)
Mox.defmock(MBTA.Api.Mock, for: MBTA.Api.Behaviour)
Mox.defmock(MBTA.Api.Services.Mock, for: MBTA.Api.Services)

Mox.defmock(OpenTripPlannerClient.Mock, for: OpenTripPlannerClient.Behaviour)
Mox.defmock(Predictions.Phoenix.PubSub.Mock, for: Phoenix.Channel)
Mox.defmock(Predictions.PubSub.Mock, for: [GenServer, Predictions.PubSub.Behaviour])
Mox.defmock(Predictions.Store.Mock, for: Predictions.Store.Behaviour)
Mox.defmock(Dotcom.UpcomingDepartures.Mock, for: Dotcom.UpcomingDepartures.Behaviour)
Mox.defmock(Dotcom.PredictedSchedules.Mock, for: Dotcom.PredictedSchedules.Behaviour)

# Repos
Mox.defmock(Alerts.Repo.Mock, for: Alerts.Repo.Behaviour)
Mox.defmock(Facilities.Repo.Mock, for: Facilities.Repo.Behaviour)
Mox.defmock(Predictions.Repo.Mock, for: Predictions.Repo.Behaviour)
Mox.defmock(Routes.Repo.Mock, for: Routes.Repo.Behaviour)
Mox.defmock(RoutePatterns.Repo.Mock, for: RoutePatterns.Repo.Behaviour)
Mox.defmock(Schedules.Repo.Mock, for: Schedules.Repo.Behaviour)
Mox.defmock(Schedules.RepoCondensed.Mock, for: Schedules.RepoCondensed.Behaviour)
Mox.defmock(Services.Repo.Mock, for: Services.Repo.Behaviour)
Mox.defmock(Stops.Repo.Mock, for: Stops.Repo.Behaviour)
Mox.defmock(Vehicles.Repo.Mock, for: Vehicles.Repo.Behaviour)

# System Status
Mox.defmock(Dotcom.SystemStatus.SubwayCache.Mock, for: Dotcom.SystemStatus.SubwayCache.Behaviour)

Mox.defmock(Dotcom.SystemStatus.CommuterRailCache.Mock,
  for: Dotcom.SystemStatus.CommuterRailCache.Behaviour
)

# Schedule Finder
Mox.defmock(Dotcom.ScheduleFinder.Mock, for: Dotcom.ScheduleFinder.Behaviour)
