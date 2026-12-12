defmodule ExOwm.Api do
  @moduledoc """
  This module contains functions for interacting with the OpenWeatherMap API.
  It builds request URLs, makes API calls using Req, and parses responses.

  Request options, including `:req_options`, are documented in `ExOwm`.
  """
  alias ExOwm.{Endpoint, Location, RequestURL, RetryAfter}

  @retry_statuses [408, 500, 502, 503, 504]
  @retry_transport_reasons [:timeout, :econnrefused, :closed]
  @max_retry_after_seconds 60
  @reserved_req_options [:method, :url, :params]

  @doc """
  Builds a request URL based on the given parameters, calls the OWM API,
  and parses the JSON response.

  ## Parameters

    - `api_call_type` (atom): The type of API call (e.g., `:get_weather`, `:get_current_weather`).
    - `location` (%ExOwm.Location{}): The location struct.
    - `opts` (keyword): Optional parameters for the API call (e.g., type, mode, units, cnt, lang).

  ## Returns

    - `{:ok, map | list}`: The parsed JSON response.
    - `{:error, term}`: An error atom.
    - `{:error, term, term}`: An error tuple containing the error type and the response.
  """
  @spec send_and_parse_request(atom, Location.t(), keyword) ::
          {:ok, map | list} | {:error, term} | {:error, term, term}
  def send_and_parse_request(api_call_type, %Location{} = location, opts) do
    api_call_type
    |> Endpoint.fetch_by_api_type!()
    |> RequestURL.build_request(location, opts)
    |> request(opts)
  end

  @doc false
  @spec request(RequestURL.request(), keyword) ::
          {:ok, map | list} | {:error, term} | {:error, term, term}
  def request(%{base_url: base_url, path: path, params: params}, opts) do
    [
      method: :get,
      base_url: base_url,
      url: path,
      params: params ++ RequestURL.api_key_params(),
      retry: &retry?/2
    ]
    |> Keyword.merge(reject_reserved!(Application.get_env(:ex_owm, :req_options, [])))
    |> Keyword.merge(reject_reserved!(Keyword.get(opts, :req_options, [])))
    |> Req.new()
    |> Req.Request.prepend_response_steps(ex_owm_retry_after: &RetryAfter.sanitize/1)
    |> Req.request()
    |> handle_response()
  end

  defp reject_reserved!(req_options) do
    case req_options |> Keyword.take(@reserved_req_options) |> Keyword.keys() do
      [] ->
        req_options

      keys ->
        raise ArgumentError,
              ":req_options must not set #{inspect(keys)}: ExOwm sets the request " <>
                "method, URL and query parameters itself"
    end
  end

  defp handle_response({:ok, %Req.Response{status: 200} = response}),
    do: handle_success_response(response)

  defp handle_response({:ok, %Req.Response{status: status, body: body}})
       when status in [400, 401, 404],
       do: handle_error_response(status, body)

  defp handle_response({:ok, %Req.Response{status: status} = response}),
    do: {:error, :unknown_api_response, %{status: status, response: response}}

  defp handle_response({:error, exception}), do: {:error, exception}

  defp handle_success_response(%Req.Response{body: body}) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> json_result(decoded)
      {:error, reason} -> {:error, {:json_decode_error, reason}}
    end
  end

  defp handle_success_response(%Req.Response{body: body}), do: json_result(body)

  defp json_result(data) when is_map(data) or is_list(data), do: {:ok, data}
  defp json_result(data), do: {:error, {:json_decode_error, {:unexpected_body, data}}}

  defp handle_error_response(404, body), do: {:error, :not_found, parse_error_body(body)}
  defp handle_error_response(400, body), do: {:error, :bad_request, parse_error_body(body)}
  defp handle_error_response(401, body), do: {:error, :api_key_invalid, parse_error_body(body)}

  defp parse_error_body(body) when is_map(body), do: body

  defp parse_error_body(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> decoded
      {:error, _} -> %{"error" => body}
    end
  end

  defp parse_error_body(body), do: %{"error" => body}

  defp retry?(_request, %Req.Response{status: status} = response) do
    status in @retry_statuses and
      (RetryAfter.seconds(response) || 0) <= @max_retry_after_seconds
  end

  defp retry?(_request, %Req.TransportError{reason: reason}),
    do: reason in @retry_transport_reasons

  defp retry?(_request, _response_or_exception), do: false
end
