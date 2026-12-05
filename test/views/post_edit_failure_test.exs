defmodule Bonfire.UI.Posts.PostEditFailureTest do
  @moduledoc "Saving an edit that fails shows an error and leaves the page working, rather than crashing the LiveView."
  use Bonfire.UI.Posts.ConnCase, async: false
  use Bonfire.Common.Utils

  alias Bonfire.Social.PostContents

  setup do
    Process.put(:federating, false)

    account = fake_account!()
    me = fake_user!(account)

    {:ok, post} =
      Bonfire.Posts.publish(
        current_user: me,
        post_attrs: %{post_content: %{html_body: "<p>original text</p>"}},
        boundary: "public"
      )

    {:ok, view, _html} = live(conn(user: me, account: account), "/@" <> me.character.username)

    %{me: me, post: post, view: view}
  end

  test "an edit that can be saved is confirmed", %{post: post, view: view} do
    html =
      render_hook(view, "Bonfire.Posts:edit", %{
        "post_id" => post.id,
        "html_body" => "<p>control edit</p>"
      })

    assert html =~ "Edited!"
    assert PostContents.get(post.id) |> e(:html_body, nil) =~ "control edit"
  end

  test "an edit the changeset rejects shows an error and keeps the LiveView alive", %{
    post: post,
    view: view
  } do
    # a body that is not text is rejected by the changeset
    html =
      render_hook(view, "Bonfire.Posts:edit", %{
        "post_id" => post.id,
        "html_body" => %{"not" => "text"}
      })

    assert Process.alive?(view.pid)
    assert html =~ "Could not save your edit"
    refute html =~ "Edited!"
  end
end
