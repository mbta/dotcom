defmodule Dotcom.ScheduleFinder.TripDetails do
  @moduledoc """
  A struct representing trip details, including a list of stops
  visited (stop name, stop id, and arrival time), as well as
  the vehicle's status.
  """

  defstruct [
    :stops,
    :vehicle_info
  ]

  @type t :: %__MODULE__{
          stops: [__MODULE__.TripStop.t() | Dotcom.InSeatTransfers.TripHeading.t()],
          vehicle_info: nil | __MODULE__.VehicleInfo.t()
        }

  @type time_t() :: {:time, DateTime.t()} | {:status, String.t()}

  defmodule TripStop do
    @moduledoc """
    A simple struct representing the stops visited and arrival times as part of a `TripDetails`.
    """

    alias Dotcom.ScheduleFinder.TripDetails

    defstruct [
      :cancelled?,
      :platform_name,
      :stop_id,
      :stop_name,
      :stop_sequence,
      :time
    ]

    @type t :: %__MODULE__{
            cancelled?: boolean(),
            platform_name: nil | String.t(),
            stop_id: Stops.Stop.id_t(),
            stop_name: String.t(),
            stop_sequence: non_neg_integer(),
            time: TripDetails.time_t()
          }
  end

  defmodule VehicleInfo do
    @moduledoc """
    A struct representing the status of a vehicle associated with the trip
    """

    alias Dotcom.ScheduleFinder.TripDetails

    defstruct [
      :crowding,
      :departure_time,
      :platform_name,
      :prediction_status,
      :status,
      :stop_id,
      :stop_name,
      :stop_sequence,
      :vehicle_name
    ]

    @type trip_vehicle_status_t() ::
            Vehicles.Vehicle.status()
            | :location_not_available

    @type t :: %__MODULE__{
            crowding: Vehicles.Vehicle.crowding(),
            departure_time: TripDetails.time_t(),
            platform_name: nil | String.t(),
            prediction_status: nil | String.t(),
            status: trip_vehicle_status_t(),
            stop_id: Stops.Stop.id_t(),
            stop_name: String.t(),
            stop_sequence: non_neg_integer(),
            vehicle_name: nil | String.t()
          }
  end

  import Dotcom.Utils.Time, only: [truncate: 2]

  alias Dotcom.InSeatTransfers
  alias Dotcom.InSeatTransfers.TripHeading
  alias Dotcom.ScheduleFinder
  alias Predictions.Prediction
  alias Routes.Route
  alias Schedules.{Schedule, Trip}
  alias Vehicles.Vehicle

  @routes_repo Application.compile_env!(:dotcom, :repo_modules)[:routes]
  @stops_repo Application.compile_env!(:dotcom, :repo_modules)[:stops]

  @doc """
  Builds trip details from the predicted schedules of a trip.

  If `trip_ids` is given, it lists the trip followed by its in-seat transfer
  trips, in order. Predicted schedules are ordered by trip according to that
  list, and a `TripHeading` marks where each subsequent trip begins.
  Predicted schedules for trips not in that list are treated as part of the
  first trip.
  """
  @spec trip_details(%{
          required(:predicted_schedules) => [PredictedSchedule.t()],
          required(:trip_vehicle) => Vehicles.Vehicle.t() | nil,
          optional(:trip_ids) => [Trip.id_t()]
        }) :: __MODULE__.t()
  def trip_details(%{predicted_schedules: predicted_schedules, trip_vehicle: vehicle} = args) do
    trip_index_fn = trip_index_fn(Map.get(args, :trip_ids, []))

    upcoming_predicted_schedules =
      predicted_schedules
      |> Enum.sort_by(&{trip_index_fn.(&1), PredictedSchedule.stop_sequence(&1)})
      |> drop_predicted_schedules_before_current_station(vehicle)

    vehicle_info =
      vehicle_info(vehicle, upcoming_predicted_schedules) |> add_vehicle_name(vehicle)

    stops =
      upcoming_predicted_schedules
      |> InSeatTransfers.insert_trip_headings(trip_index_fn, &trip_heading/1)
      |> Enum.map(fn
        %TripHeading{} = heading -> heading
        ps -> trip_stop(ps)
      end)
      |> drop_first_trip_stop_if_vehicle_is_stopped(vehicle_info)

    %__MODULE__{
      stops: stops,
      vehicle_info: vehicle_info
    }
  end

  defp trip_index_fn(trip_ids) do
    trip_indexes = trip_ids |> Enum.with_index() |> Map.new()

    &Map.get(trip_indexes, PredictedSchedule.trip_id(&1), 0)
  end

  defp trip_heading(predicted_schedule) do
    trip = PredictedSchedule.trip(predicted_schedule)

    %TripHeading{
      headsign: trip && trip.headsign,
      route: PredictedSchedule.route(predicted_schedule)
    }
  end

  defp trip_stop(ps) do
    stop = ps |> PredictedSchedule.stop()

    %TripStop{
      cancelled?: PredictedSchedule.cancelled?(ps),
      platform_name: platform_name(ps),
      stop_id: stop.id,
      stop_name: stop.name,
      stop_sequence: PredictedSchedule.stop_sequence(ps),
      time: trip_stop_time(ps)
    }
  end

  defp add_vehicle_name(vehicle_info, nil), do: vehicle_info

  defp add_vehicle_name(vehicle_info, vehicle) do
    vehicle_id = Map.get(vehicle, :id, nil)

    mode =
      if is_nil(vehicle.route_id) do
        nil
      else
        vehicle.route_id |> @routes_repo.get() |> Route.type_atom()
      end

    # Only add vehicle names for ferries (for now?) Turns out busses have vehicle IDs too.
    # While it is cool to see that "The Y1795" is approaching, I'm not sure that's what we want
    if mode == :ferry do
      vehicle_info
      |> Map.put(:vehicle_name, boat_name(vehicle_id))
    else
      vehicle_info
    end
  end

  defp trip_stop_time(predicted_schedule) do
    %Route{type: route_type} = PredictedSchedule.route(predicted_schedule)
    status = PredictedSchedule.status(predicted_schedule)
    display_time = predicted_schedule |> PredictedSchedule.display_time()

    if route_type in [0, 1] && status do
      {:status, status}
    else
      if display_time do
        {:time, display_time |> truncate(:minute)}
      end
    end
  end

  defp platform_name(predicted_schedule) do
    %Route{type: route_type} = PredictedSchedule.route(predicted_schedule)

    stop_id =
      predicted_schedule
      |> PredictedSchedule.stop()
      |> Map.get(:id)

    predicted_schedule
    |> PredictedSchedule.platform_stop_id()
    |> @stops_repo.get()
    |> Kernel.then(& &1.platform_name)
    |> ScheduleFinder.platform_name_for_stop(route_type, stop_id)
  end

  defp vehicle_info(nil, [
         %PredictedSchedule{
           schedule: %Schedule{arrival_time: nil, departure_time: departure_time, stop: stop},
           prediction: nil
         } = ps
         | _
       ]) do
    %VehicleInfo{
      departure_time: {:time, departure_time |> truncate(:minute)},
      platform_name: platform_name(ps),
      status: :scheduled_to_depart,
      stop_id: stop.id,
      stop_name: stop.name
    }
  end

  defp vehicle_info(nil, _), do: %VehicleInfo{status: :location_unavailable}

  defp vehicle_info(%Vehicle{stop_id: nil}, _), do: %VehicleInfo{status: :location_unavailable}

  defp vehicle_info(
         %Vehicle{
           crowding: crowding,
           status: :stopped,
           stop_id: stop_id,
           stop_sequence: stop_sequence,
           trip_id: vehicle_trip_id
         },
         [
           %PredictedSchedule{
             prediction: %Prediction{
               arrival_time: nil,
               status: prediction_status,
               trip: %Trip{id: prediction_trip_id}
             }
           } = ps
           | _
         ]
       )
       when prediction_trip_id == vehicle_trip_id do
    stop = @stops_repo.get(stop_id)

    %VehicleInfo{
      crowding: crowding,
      departure_time: trip_stop_time(ps),
      platform_name: platform_name(ps),
      prediction_status: prediction_status,
      status: :waiting_to_depart,
      stop_id: stop.parent_id || stop.id,
      stop_name: stop.name,
      stop_sequence: stop_sequence
    }
  end

  defp vehicle_info(
         %Vehicle{
           crowding: crowding,
           status: status,
           stop_id: stop_id,
           stop_sequence: stop_sequence,
           trip_id: vehicle_trip_id
         },
         [
           %PredictedSchedule{
             prediction: %Prediction{
               status: prediction_status,
               trip: %Trip{id: prediction_trip_id}
             }
           } = ps
           | _
         ]
       )
       when prediction_trip_id == vehicle_trip_id do
    stop = @stops_repo.get(stop_id)

    %VehicleInfo{
      crowding: crowding,
      platform_name: platform_name(ps),
      prediction_status: prediction_status,
      status: status,
      stop_id: stop.parent_id || stop.id,
      stop_name: stop.name,
      stop_sequence: stop_sequence
    }
  end

  defp vehicle_info(
         %Vehicle{
           crowding: crowding,
           status: status,
           stop_id: stop_id,
           stop_sequence: stop_sequence
         },
         []
       ) do
    stop = @stops_repo.get(stop_id)

    %VehicleInfo{
      crowding: crowding,
      status: status,
      stop_id: stop.parent_id || stop.id,
      stop_name: stop.name,
      stop_sequence: stop_sequence
    }
  end

  defp vehicle_info(_, _),
    do: %VehicleInfo{status: :finishing_another_trip}

  defp drop_predicted_schedules_before_current_station(predicted_schedules, nil),
    do: predicted_schedules

  defp drop_predicted_schedules_before_current_station(predicted_schedules, %Vehicle{} = vehicle),
    do:
      predicted_schedules
      |> Enum.reject(
        &(PredictedSchedule.trip_id(&1) == vehicle.trip_id &&
            PredictedSchedule.stop_sequence(&1) < vehicle.stop_sequence)
      )

  defp drop_first_trip_stop_if_vehicle_is_stopped(
         [_trip_stop_to_drop | remaining_trip_stops],
         %VehicleInfo{status: status}
       )
       when status in [:stopped, :scheduled_to_depart, :waiting_to_depart],
       do: remaining_trip_stops

  defp drop_first_trip_stop_if_vehicle_is_stopped(trip_stops, _vehicle_info), do: trip_stops

  defp boat_name(nil = _name) do
    nil
  end

  defp boat_name(name) do
    name
    |> String.split(" ")
    |> Enum.map_join(
      " ",
      &String.capitalize/1
    )
  end
end
