defmodule Bonfire.UI.Posts.PostLive do
  use Bonfire.UI.Common.Web, :surface_live_view

  # import Untangle
  alias Bonfire.Social.Threads

  declare_extension(l("UI for posts"),
    icon: "ph:article-ny-times-duotone",
    emoji: "📝",
    description: l("User interface for writing and reading posts.")
  )

  # a link with an empty reply id (a trailing slash) puts the level in its place, which is no id
  on_mount {Bonfire.UI.Common.LivePlugs.RequireUidParams, ["reply_id"]}
  on_mount {LivePlugs, [Bonfire.UI.Me.LivePlugs.LoadCurrentUser]}

  def mount(params, session, socket) do
    # is_guest? = is_nil(current_user_id(socket))

    {:ok,
     socket
     |> assign(
       page_title: l("Post"),
       #  is_guest?: is_guest?,
       #  without_sidebar: is_guest?,
       #  without_secondary_widgets: is_guest?,
       #  no_header: is_guest?,
       no_mobile_header: true,
       thread_title: "Post",
       page: "discussion",
       #  to_circles: [],
       participants: nil,

       #  smart_input_opts: %{prompt: l("Reply")},
       activity: nil,
       include_path_ids: nil,
       back: true,
       showing_within: :thread,
       object: nil,
       object_not_permitted: nil,
       remote_interaction_url: nil,
       #  sidebar_widgets: [
       #    users: [
       #      secondary: [
       #       {Bonfire.Tag.Web.WidgetTagsLive, []}
       #      ]
       #    ],
       #    guests: [
       #      secondary: nil
       #    ]
       #  ],
       #  without_sidebar: true,
       post_id: nil,
       thread_id: nil,
       reply_id: nil,
       page_info: nil,
       replies: nil,
       threaded_replies: nil,
       thread_mode:
         (maybe_to_atom(e(params, "mode", nil)) ||
            Settings.get(
              [Bonfire.UI.Social.ThreadLive, :thread_mode],
              nil,
              assigns(socket)[:__context__]
            ))
         |> debug("thread mode"),
       search_placeholder: nil,
       #  to_boundaries: nil,
       loading: false,
       accepts_markdown?: http_accepts?(session, "text/markdown")
     )}
  end

  def handle_params(%{"id" => "comment_" <> comment_id}, _url, socket)
      when is_binary(comment_id) do
    # deprecated - keeping to avoid broken links
    debug(comment_id, "comment_id that needs redirection")

    # Try to find the thread_id for this comment (optimized query)
    current_user = current_user(socket)

    with thread_id when is_binary(thread_id) <-
           Threads.fetch_thread_id(comment_id, current_user: current_user) do
      redirect_to_thread_comment(socket, thread_id, comment_id)
    else
      error ->
        debug(error, "Could not find thread for comment")

        {:noreply,
         assign_error(socket, l("Comment not found or you don't have permission to view it"))}
    end
  end

  def handle_params(%{"id" => thread_id} = params, _url, socket) do
    # Strip .md suffix if present - TOOD: do same for RSS
    reply_id = e(params, "reply_id", nil)

    maybe_md_id = String.replace_suffix(reply_id || thread_id, ".md", "")

    # Check if requesting markdown format
    if (maybe_md_id != thread_id and maybe_md_id != reply_id) or
         assigns(socket)[:accepts_markdown?] do
      {:noreply, redirect_to(socket, "/post/markdown/#{maybe_md_id}")}
    else
      # render the HTML view as usual

      socket =
        socket
        |> assign(
          params: params,
          post_id: thread_id,
          thread_id: thread_id,
          reply_id: reply_id,
          #  url: url
          include_path_ids:
            maybe_apply(Bonfire.Social.Threads.LiveHandler, :maybe_include_path_ids, [
              reply_id,
              e(params, "level", nil),
              e(assigns(socket), :__context__, nil) || assigns(socket)
            ])
        )

      with %Phoenix.LiveView.Socket{} = socket <-
             maybe_apply(Bonfire.Social.Objects.LiveHandler, :load_object_assigns, [socket],
               fallback_return: {:error, :not_found}
             ) do
        case maybe_apply(Bonfire.Social.Objects.LiveHandler, :reply_in_thread, [socket, reply_id]) do
          nil ->
            {:noreply,
             maybe_apply(Bonfire.Social.Objects.LiveHandler, :assign_thread_bell, [socket],
               fallback_return: socket
             )}

          in_thread ->
            {:noreply, redirect_to(socket, in_thread)}
        end
      else
        {:error, :not_found} ->
          error(thread_id, "Post not found")
          {:error, :not_found}

        #   {:noreply, socket
        #   |> assign(:object, :not_found)}

        {:error, e} ->
          error(e)
          {:noreply, assign_error(socket, e)}

        other ->
          error(other)
          {:noreply, socket}
      end
    end
  end

  def handle_params(_params, _url, socket) do
    {:noreply,
     socket
     |> redirect_to(path(:write))}
  end

  # moved to `Bonfire.Social.Objects.LiveHandler.reply_in_thread/2`, which the discussion page shares
  # defp reply_in_thread(socket, nil) do
  #   assigns = assigns(socket)
  #
  #   if object = assigns[:object] do
  #     Bonfire.Social.Threads.permalink(
  #       object,
  #       e(object, :replied, nil) || e(assigns[:activity], :replied, nil)
  #     )
  #   end
  # end
  #
  # defp reply_in_thread(_socket, _reply_id), do: nil

  defp redirect_to_thread_comment(socket, thread_id, comment_id) do
    debug(thread_id, "redirecting to thread")

    redirect_path = "/discussion/#{thread_id}/reply/#{comment_id}"

    {:noreply,
     socket
     |> redirect_to(redirect_path)}
  end
end
