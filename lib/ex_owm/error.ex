defmodule ExOwm.Error do
  @moduledoc """
  One struct for every error ExOwm can return.

  ExOwm 2.x returns errors as 2- or 3-element tuples (see `t:ExOwm.error/0`). Pass any
  result through `normalize/1` to get `{:ok, data}` or `{:error, %ExOwm.Error{}}`:

      location = ExOwm.Location.by_city("Warsaw")

      case location |> ExOwm.current_weather() |> ExOwm.Error.normalize() do
        {:ok, weather} -> {:ok, weather}
        {:error, %ExOwm.Error{reason: :not_found}} -> {:error, "unknown city"}
        {:error, %ExOwm.Error{} = error} -> {:error, error.message}
      end

  ExOwm 3.0 will return this struct directly, so code written this way keeps working.

  ## Reasons

  | `reason` | Cause | Worth retrying? |
  |---|---|---|
  | `:bad_request` | HTTP 400, invalid parameters | No |
  | `:unauthorized` | HTTP 401, wrong or inactive key, or a subscription without this endpoint | No |
  | `:not_found` | HTTP 404, unknown location | No |
  | `:rate_limited` | HTTP 429, quota used up | Later, see `retry_after` |
  | `:server_error` | HTTP 5xx | Later, see `retry_after` |
  | `:http_error` | Any other HTTP status, e.g. 403 | Usually not |
  | `:transport_error` | No usable response: timeout, refused connection, too many redirects, ... | Timeouts and connection errors: yes |
  | `:invalid_response` | The response body is not a JSON object or array, or could not be decoded | No |
  | `:task_exit` | Batch functions only: the location timed out or its task crashed | Timeout (`cause: :timeout`): yes |

  ## Logging

  `message` never contains the API key, the crash reason or the stacktrace of a batch task,
  so it is safe to log. `body` is whatever the server sent.
  """

  alias ExOwm.{RequestURL, RetryAfter}

  @undecodable_body_errors [Req.ArchiveError, Req.ChecksumMismatchError, Req.DecompressError]

  defexception [
    :reason,
    :status,
    :body,
    :retry_after,
    :cause,
    message: "OpenWeatherMap request failed"
  ]

  @typedoc "Error category, see the table in the module documentation."
  @type reason ::
          :bad_request
          | :unauthorized
          | :not_found
          | :rate_limited
          | :server_error
          | :http_error
          | :transport_error
          | :invalid_response
          | :task_exit

  @typedoc """
  The error struct.

    * `reason` - error category
    * `status` - HTTP status, `nil` when there was no response or its status is not known
    * `message` - OpenWeatherMap's own message if it sent one, otherwise a short description
    * `body` - decoded response body; a body that is not a JSON object is wrapped as
      `%{"error" => body}`. `nil` when there is none
    * `retry_after` - **seconds** to wait, from the `retry-after` header of a 429 or 503
      response. `0` if the date it gives has passed, `nil` if it is missing or invalid
    * `cause` - low-level cause of a `:transport_error` (`:timeout`, `:econnrefused`,
      `:closed`, `:nxdomain`, ...), or `:timeout` for a `:task_exit` caused by the batch
      `:timeout`. `nil` otherwise
  """
  @type t :: %__MODULE__{
          __exception__: true,
          reason: reason(),
          status: pos_integer() | nil,
          message: String.t(),
          body: map() | nil,
          retry_after: non_neg_integer() | nil,
          cause: atom() | nil
        }

  @doc """
  Converts the error in an ExOwm result to `ExOwm.Error`.

  `{:ok, data}` and errors that are already normalized are returned unchanged. Batch
  functions return a list of results, so map over it:

      locations
      |> ExOwm.current_weather_batch()
      |> Enum.map(&ExOwm.Error.normalize/1)

  ## Examples

      iex> ExOwm.Error.normalize({:ok, %{"name" => "Warsaw"}})
      {:ok, %{"name" => "Warsaw"}}

      iex> {:error, error} =
      ...>   ExOwm.Error.normalize({:error, :not_found, %{"message" => "city not found"}})
      iex> {error.reason, error.status, error.message}
      {:not_found, 404, "city not found"}

  """
  @spec normalize({:ok, data} | ExOwm.error()) :: {:ok, data} | {:error, t()} when data: term()
  def normalize({:ok, _data} = result), do: result
  def normalize({:error, %__MODULE__{}} = result), do: result
  def normalize({:error, reason}), do: {:error, from_reason(reason)}
  def normalize({:error, reason, details}), do: {:error, from_details(reason, details)}

  defp from_details(:bad_request, body), do: from_status(400, body)
  defp from_details(:api_key_invalid, body), do: from_status(401, body)
  defp from_details(:not_found, body), do: from_status(404, body)

  defp from_details(:unknown_api_response, %{status: status, response: %Req.Response{} = response})
       when is_integer(status),
       do: %{from_status(status, response.body) | retry_after: RetryAfter.seconds(response)}

  defp from_details(:unknown_api_response, %{status: status}) when is_integer(status),
    do: from_status(status, nil)

  defp from_details(_reason, _details), do: from_reason(nil)

  defp from_reason({:json_decode_error, reason}), do: %{invalid_response(reason) | status: 200}

  defp from_reason({:task_exit, :timeout}),
    do: %__MODULE__{reason: :task_exit, cause: :timeout, message: "batch task timed out"}

  defp from_reason({:task_exit, _reason}),
    do: %__MODULE__{reason: :task_exit, message: "batch task crashed"}

  defp from_reason(%Jason.DecodeError{} = exception), do: invalid_response(exception)

  defp from_reason(%module{} = exception) when module in @undecodable_body_errors,
    do: invalid_response(exception)

  # Not Exception.message/1: for Req.HTTPError it can include the request target with `appid`.
  defp from_reason(%module{} = exception) do
    cause = exception |> Map.get(:reason) |> cause()

    %__MODULE__{
      reason: :transport_error,
      cause: cause,
      message: "request failed: #{cause || inspect(module)}"
    }
  end

  defp from_reason(_reason), do: %__MODULE__{reason: :transport_error, message: "request failed"}

  defp from_status(status, body) do
    body = decode_body(body)

    %__MODULE__{
      reason: status_reason(status),
      status: status,
      body: body,
      message: upstream_message(body) || "OpenWeatherMap returned HTTP #{status}"
    }
  end

  defp status_reason(400), do: :bad_request
  defp status_reason(401), do: :unauthorized
  defp status_reason(404), do: :not_found
  defp status_reason(429), do: :rate_limited
  defp status_reason(status) when status in 500..599, do: :server_error
  defp status_reason(_status), do: :http_error

  defp invalid_response(reason) do
    %__MODULE__{
      reason: :invalid_response,
      body: undecoded_body(reason),
      message: "unexpected response body"
    }
  end

  defp undecoded_body(%Jason.DecodeError{data: data}), do: decode_body(data)
  defp undecoded_body({:unexpected_body, body}), do: decode_body(body)
  defp undecoded_body(_reason), do: nil

  defp decode_body(body) when body in [nil, "", %{"error" => ""}], do: nil
  defp decode_body(body) when is_map(body), do: body

  defp decode_body(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} when is_map(decoded) -> decoded
      {:ok, decoded} -> %{"error" => decoded}
      {:error, _reason} -> %{"error" => body}
    end
  end

  defp decode_body(body), do: %{"error" => body}

  defp upstream_message(%{"message" => message}) when is_binary(message) do
    if String.trim(message) != "", do: redact_api_key(message)
  end

  defp upstream_message(_body), do: nil

  defp redact_api_key(message) do
    case RequestURL.api_key_params() do
      [{_name, ""}] -> message
      [{_name, api_key}] -> String.replace(message, api_key, "[FILTERED]")
    end
  end

  defp cause(reason) when is_atom(reason), do: reason
  defp cause(reason) when is_tuple(reason) and is_atom(elem(reason, 0)), do: elem(reason, 0)
  defp cause(_reason), do: nil
end
