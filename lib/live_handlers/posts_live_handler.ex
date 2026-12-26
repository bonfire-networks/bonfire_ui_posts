defmodule Bonfire.Posts.LiveHandler do
  use Bonfire.UI.Common.Web, :live_handler
  import Untangle
  use Bonfire.Common.Utils
  alias Bonfire.Posts
  # alias Bonfire.Social.PostContents
  # alias Bonfire.Data.Social.Post
  # alias Ecto.Changeset

  @doc """
  Transform form params (`to_circles`, `verb_permissions`) into the backend
  shape the boundary/publish opts expect — a `{to_circles, verb_grants}`
  tuple. Public so other composers (poll, page, …) can reuse the same
  audience/verb plumbing the post composer does.
  """
  def transform_circles_for_backend(params) do
    # case params["verb_permissions_json"] do
    #   json when is_binary(json) and json != "" ->
    #     with {:ok, verb_permissions} <- Jason.decode(json) |> debug("decoded verb_permissions") do
    #       do_transform_circles_for_backend(params["to_circles"], verb_permissions)
    #     else
    #       e ->
    #         warn(e, "invalid verb_permissions_json, using raw data")
    #         do_transform_circles_for_backend(params["to_circles"], params["verb_permissions"])
    #     end

    #   _ ->
    debug("no verb_permissions_json, using raw data")
    do_transform_circles_for_backend(params["to_circles"], params["verb_permissions"])
    # end
  end

  defp do_transform_circles_for_backend(to_circles, verb_permissions) do
    {
      normalize_circles_from_params(to_circles || []),
      if not is_nil(verb_permissions) and verb_permissions != %{} do
        # Transform verb permissions to direct verb grants format
        Bonfire.Boundaries.VerbGrants.transform_to_verb_grants_format(verb_permissions)
      else
        # Fallback to raw form data
        debug("empty verb_permissions, using to_circles only")
        []
      end
    }
  end

  # Helper to normalize circles from form params to expected format
  defp normalize_circles_from_params(circles) when is_map(circles) do
    Enum.map(circles, fn {circle_id, role} ->
      {%{id: circle_id}, role}
    end)
  end

  defp normalize_circles_from_params(circles) when is_list(circles), do: circles
  defp normalize_circles_from_params(_), do: []

  def handle_event("post", %{"create_object_type" => "message"} = params, socket) do
    maybe_apply(Bonfire.Messages.LiveHandler, :send_message, [params, socket])
    # |> debug("ress")
  end

  def handle_event("post", %{"post" => %{"create_object_type" => "message"}} = params, socket) do
    maybe_apply(Bonfire.Messages.LiveHandler, :send_message, [params, socket])
    # |> debug("ress")
  end

  # if not a message, it's a post by default
  def handle_event("post", params, socket) do
    debug(params, "post_paramssss")

    with {:ok, published} <- publish_post(params, socket, post_publish_extra_opts(params)) do
      debug(published, "published!")

      activity = e(published, :activity, nil)
      thread = e(activity, :replied, :thread, nil) || e(activity, :replied, :thread_id, nil)
      object_id = e(activity, :object_id, nil) || e(activity, :object, :id, nil)

      thread_level = length(e(activity, :replied, :path, []))

      # a post scheduled for later has a future-dated id, and its page is hidden until then
      scheduled? =
        Bonfire.Common.DatesTimes.compare(object_id, Bonfire.Common.DatesTimes.now()) == :gt

      thread_url =
        if thread do
          if is_struct(thread) do
            path(thread)
          else
            "/discussion/#{uid(thread)}"
          end
        else
          nil
        end

      permalink =
        if thread_url && uid(thread) != object_id do
          if thread_level != 0 do
            "#{thread_url}/reply/#{thread_level}/#{object_id}"
          else
            "#{thread_url}/reply/#{object_id}"
          end
        else
          "#{path(e(activity, :object, nil) || activity)}#"
        end

      {
        :noreply,
        socket
        # |> Bonfire.UI.Common.SmartInput.LiveHandler.close_smart_input()
        |> Bonfire.UI.Common.SmartInput.LiveHandler.reset_input()
        |> assign_flash(
          :info,
          if scheduled? do
            "<span>#{l("Scheduled for %{date}", date: Bonfire.Common.DatesTimes.format(object_id))}</span>"
          else
            "<span>#{l("Posted!")}</span> <a href='#{permalink}' target='_top' class='ml-2 link link-hover font-medium text-primary'>#{l("Show")} →</a>"
          end
        )
      }
    else
      e ->
        error(e, "Could not publish your post")

        {
          :noreply,
          socket
          |> Bonfire.UI.Common.SmartInput.LiveHandler.refused()
          |> assign_error(
            case Errors.error_msg(e) do
              reason when is_binary(reason) and reason != "" ->
                l("Could not publish your post") <> ": " <> reason

              _ ->
                l("Could not publish your post")
            end
          )
        }
    end
  end

  def handle_event("edit", %{"post_id" => id} = attrs, socket) do
    current_user = current_user_required!(socket)

    with {:ok, updated} <- Bonfire.Social.PostContents.edit(current_user, id, attrs) do
      # TODO: update activity assigns with edits
      Bonfire.UI.Common.OpenModalLive.close()

      {:noreply,
       socket
       |> assign(:object, Map.put(assigns(socket)[:object] || %{}, :post_content, updated))
       |> assign_flash(:info, l("Edited!"))}
    else
      # TODO: nothing returns this (`PostContents.edit` only returns `{:ok, content}`, `{:error, _}` or `nil`), remove or make `edit` return it when nothing changed
      # {:ok, :no_changes} ->
      #   Bonfire.UI.Common.OpenModalLive.close()
      #   {:noreply, socket}

      nil ->
        # TODO: `edit` returns nil when the user may not edit the post or it's gone, so the modal closes with no message and the user doesn't know the edit wasn't saved; show an error flash
        Bonfire.UI.Common.OpenModalLive.close()
        {:noreply, socket}

      {:error, e} ->
        error(e, "Could not save the edit")

        {:noreply, assign_error(socket, l("Could not save your edit"))}
    end
  end

  # def toggle_minimized_composer(js \\ %JS{}) do
  #   js
  #   |> JS.toggle(to: ".smart_input_show_on_minimize", in: "fade-in-scale", out: "fade-out-scale")
  # end

  def handle_event("write_error", _, socket) do
    Bonfire.UI.Common.NotificationLive.error_template(assigns(socket))
    |> write_feedback(socket)
  end

  def handle_event("write_feedback", _, socket) do
    write_feedback(
      Settings.get(
        [:ui, :feedback_post_template],
        "I have a suggestion for Bonfire: \n\n@BonfireBuilders #bonfire_feedback",
        socket
      ),
      socket
    )
  end

  # def handle_event("switch_thread_mode", %{"thread_mode" => thread_mode} = _attrs, socket) do
  #   IO.inspect(thread_mode, label: "THREAD MODE")

  #   if thread_mode == "flat" do
  #     {:noreply,
  #      assign(socket,
  #        thread_mode: :thread
  #      )}
  #   else
  #     {:noreply,
  #      assign(socket,
  #        thread_mode: :flat
  #      )}
  #   end
  # end

  def handle_event("input", %{"circles" => selected_circles} = _attrs, socket)
      when is_list(selected_circles) and selected_circles != [] do
    {:noreply,
     Bonfire.Boundaries.Circles.LiveHandler.set_circles_tuples(
       :to_circles,
       selected_circles,
       socket
     )}
  end

  # no circle
  def handle_event("input", _attrs, socket) do
    {:noreply,
     socket
     |> assign(to_circles: [])}
  end

  # def handle_event("add_data", %{"activity" => activity_id}, socket) do
  #   IO.inspect("TEST")
  #   maybe_send_update(Bonfire.UI.Social.ActivityLive, "activity_component_" <> activity_id, activity_id: activity_id)
  #   {:noreply, socket}
  # end

  def write_feedback(text, socket) do
    {:noreply,
     socket
     |> Bonfire.UI.Common.SmartInput.LiveHandler.set_smart_input_text(text)}
  end

  def post_changeset(attrs \\ %{}, creator) do
    debug(attrs, "ATTRS33")
    Posts.changeset(:create, attrs, creator)
    # |> debug("pc")
  end

  # Articles reuse the whole post pipeline, only swapping the schema/type created.
  defp post_publish_extra_opts(%{"create_object_type" => t}) when t in ["article", :article],
    do: [schema: Bonfire.Articles.Article]

  defp post_publish_extra_opts(%{"post" => %{"create_object_type" => t}})
       when t in ["article", :article],
       do: [schema: Bonfire.Articles.Article]

  defp post_publish_extra_opts(_), do: []

  @doc """
  Shared helper: parse raw LiveView params and publish a post.
  Called by `handle_event("post", ...)` and any other handler (e.g. broadcast) that needs the
  full post-publish pipeline: param cleaning → changeset validation → upload handling →
  circle/permission transform → `Bonfire.Posts.publish/1`.

  Returns `{:ok, published}` or `{:error, reason}`.
  """
  def publish_post(params, socket, extra_opts \\ []) do
    upload_metadata = params["upload_metadata"]

    attrs =
      params
      |> Map.drop(["upload_metadata", "verb_permissions_json", "verb_permissions"])
      |> input_to_atoms(
        discard_unknown_keys: false,
        also_discard_unknown_nested_keys: false,
        force: false,
        including_values: false
      )

    current_user = current_user_required!(socket)

    # before any file is uploaded
    with :ok <- check_audience_chosen(params),
         %{valid?: true} <- post_changeset(attrs, current_user),
         # a refused upload is `{:error, message}`: not a pair of attrs and media, so it goes to `else`
         {attrs, uploaded_media} when is_map(attrs) <-
           live_upload_files_into(attrs, current_user, upload_metadata, socket,
             body_path: [:post, :post_content, :html_body]
           ),
         {final_to_circles, verb_grants} <- transform_circles_for_backend(params) do
      opts =
        [
          context: assigns(socket)[:__context__] || current_user,
          post_attrs:
            Posts.prepare_post_attrs(attrs, append_url: params["quoted_url"])
            |> Map.put(:uploaded_media, uploaded_media),
          boundary: e(params, "to_boundaries", "mentions"),
          to_circles: final_to_circles,
          verb_grants: verb_grants,
          context_id: e(params, "context_id", nil),
          return_epic_on_error: true,
          mentions_prefetched: true
        ]
        |> Keyword.merge(extra_opts)

      Bonfire.Posts.publish(opts)
    end
  end

  # Post is off meanwhile, but only the server can guarantee it: nobody could read such a post
  defp check_audience_chosen(params) do
    if Bonfire.UI.Common.SmartInputLive.audience_not_chosen?(params["to_boundaries"]),
      do: {:error, l("Choose who can see it first")},
      else: :ok
  end
end
