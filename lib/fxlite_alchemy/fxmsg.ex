defmodule FxliteAlchemy.Fxmsg do
  @moduledoc """
  Codec for the PDAS `<fxmsg>` XML envelope used by the FXCM fxlite platform.

  An envelope carries zero or more `<m>` messages. Each message holds `<f>`
  fields and `<l>` lists of `<g>` groups; groups themselves hold fields and
  nested lists. Field tag `9016` is the conventional parameter list, whose
  groups pair a parameter name (field `9017`) with a value (field `9018`).
  """

  defmodule Group do
    @moduledoc """
    A `<g>` group: named fields plus nested lists of further groups.
    """
    defstruct fields: %{}, lists: %{}

    @type t :: %__MODULE__{
            fields: %{String.t() => String.t()},
            lists: %{String.t() => [t()]}
          }
  end

  defmodule Message do
    @moduledoc """
    An `<m>` message: type, sequence number, fields, and lists of groups.
    """
    defstruct [:type, :seq, fields: %{}, lists: %{}]

    @type t :: %__MODULE__{
            type: String.t(),
            seq: integer() | nil,
            fields: %{String.t() => String.t()},
            lists: %{String.t() => [Group.t()]}
          }
  end

  @param_list_tag "9016"
  @param_name_tag "9017"
  @param_value_tag "9018"

  @spec parse(binary()) :: {:ok, [Message.t()]} | {:error, term()}
  def parse(xml) when is_binary(xml) do
    {document, _rest} =
      xml
      |> :binary.bin_to_list()
      |> :xmerl_scan.string(quiet: true)

    {:ok, parse_messages(document)}
  catch
    :exit, reason -> {:error, {:xml_parse_error, reason}}
  end

  @spec param(Message.t() | Group.t(), String.t()) :: String.t() | nil
  def param(%{lists: lists}, name) do
    lists
    |> Map.get(@param_list_tag, [])
    |> Enum.find_value(fn %Group{fields: fields} ->
      if fields[@param_name_tag] == name, do: fields[@param_value_tag]
    end)
  end

  @spec escape(String.t()) :: String.t()
  def escape(value) when is_binary(value) do
    value
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end

  defp parse_messages(document) do
    ~c"/fxmsg/m"
    |> :xmerl_xpath.string(document)
    |> Enum.map(&parse_message/1)
  end

  defp parse_message(element) do
    {fields, lists} = parse_children(element)

    %Message{
      type: attribute(element, :t),
      seq: parse_seq(attribute(element, :s)),
      fields: fields,
      lists: lists
    }
  end

  defp parse_children(element) do
    element
    |> child_elements()
    |> Enum.reduce({%{}, %{}}, &collect_child/2)
  end

  defp collect_child(child, {fields, lists}) do
    case element_name(child) do
      :f -> {Map.put(fields, attribute(child, :n), text_content(child)), lists}
      :l -> {fields, Map.update(lists, attribute(child, :n), parse_groups(child), & &1)}
      _other -> {fields, lists}
    end
  end

  defp parse_groups(list_element) do
    list_element
    |> child_elements()
    |> Enum.filter(&(element_name(&1) == :g))
    |> Enum.map(fn group ->
      {fields, lists} = parse_children(group)
      %Group{fields: fields, lists: lists}
    end)
  end

  defp parse_seq(nil), do: nil

  defp parse_seq(value) do
    case Integer.parse(value) do
      {seq, _rest} -> seq
      :error -> nil
    end
  end

  defp child_elements(element) do
    element
    |> elem(8)
    |> Enum.filter(&(elem(&1, 0) == :xmlElement))
  end

  defp element_name(element), do: elem(element, 1)

  defp attribute(element, name) do
    element
    |> elem(7)
    |> Enum.find_value(fn attr ->
      if elem(attr, 1) == name, do: to_string(elem(attr, 8))
    end)
  end

  defp text_content(element) do
    element
    |> elem(8)
    |> Enum.filter(&(elem(&1, 0) == :xmlText))
    |> Enum.map_join("", &to_string(elem(&1, 4)))
  end
end
