defmodule ExOwm.RetryAfter do
  @moduledoc false
  # `Req.Response.get_retry_after/1`, which Req calls when it retries, raises on malformed
  # and repeated headers. This module reads the header without raising.

  alias Req.Response

  @statuses [429, 503]
  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)
          |> Enum.with_index(1)
          |> Map.new(fn {name, number} ->
            {name, number |> Integer.to_string() |> String.pad_leading(2, "0")}
          end)

  @doc """
  Returns the delay in seconds that a 429 or 503 response asks for.

  `0` if the date in the header has passed, `nil` if the header is missing or malformed.
  """
  @spec seconds(Response.t()) :: non_neg_integer() | nil
  def seconds(%Response{status: status} = response) when status in @statuses do
    with value when is_binary(value) <- header(response), do: parse(value)
  end

  def seconds(%Response{}), do: nil

  @doc """
  Req response step that leaves only a `retry-after` header Req can parse.

  It must run before Req's `retry` step.
  """
  @spec sanitize({Req.Request.t(), Response.t()}) :: {Req.Request.t(), Response.t()}
  def sanitize({request, %Response{status: status} = response}) when status in @statuses do
    if seconds(response) do
      {request, Response.put_header(response, "retry-after", header(response))}
    else
      {request, Response.delete_header(response, "retry-after")}
    end
  end

  def sanitize(request_and_response), do: request_and_response

  defp header(response) do
    case Response.get_header(response, "retry-after") do
      [value | _] -> String.trim(value)
      [] -> nil
    end
  end

  defp parse(value) do
    case Integer.parse(value) do
      {seconds, ""} when seconds >= 0 -> seconds
      {_number, _rest} -> nil
      :error -> seconds_until(value)
    end
  end

  defp seconds_until(
         <<_weekday::binary-size(3), ", ", day::binary-size(2), " ", month::binary-size(3), " ",
           year::binary-size(4), " ", time::binary-size(8), " GMT">> = value
       ) do
    with {:ok, month} <- Map.fetch(@months, month),
         {:ok, date, 0} <- DateTime.from_iso8601("#{year}-#{month}-#{day}T#{time}Z"),
         # Req also rejects a date with the wrong weekday
         ^value <- Calendar.strftime(date, "%a, %d %b %Y %H:%M:%S GMT") do
      date |> DateTime.diff(DateTime.utc_now(:second)) |> max(0)
    else
      _invalid -> nil
    end
  end

  defp seconds_until(_value), do: nil
end
