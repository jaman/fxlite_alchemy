defmodule FxliteAlchemy.AuthTest do
  use ExUnit.Case, async: true

  alias FxliteAlchemy.Auth

  describe "salted_password/2" do
    test "matches the hash produced by the reference client" do
      salt = "UmlXbXF1WmFRbXhYY212UWdtcFp4WXVQQWJLRHhC"
      assert Auth.salted_password("qauat", salt) == "2HSiqIgBe88CNgZDxAE9LRR9JRc="
    end

    test "different passwords produce different hashes" do
      salt = "UmlXbXF1WmFRbXhYY212UWdtcFp4WXVQQWJLRHhC"
      refute Auth.salted_password("other", salt) == Auth.salted_password("qauat", salt)
    end

    test "returns an error for a salt that is not base64" do
      assert {:error, :invalid_salt} = Auth.salted_password("qauat", "!!not-base64!!")
    end
  end
end
