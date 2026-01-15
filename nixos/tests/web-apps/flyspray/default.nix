{ lib, ... }:
let
  inherit (lib) mkDefault;
in
{
  name = "flyspray";

  nodes.machine =
    { config, ... }:
    {
      services.flyspray = {
        enable = true;
        domain = "localhost";
        database = {
          type = "postgresql";
          createLocally = true;
        };
        h2o = {
          acme.enable = mkDefault false;
        };
      };
    };

  testScript = /* python */ ''
    # Setup service runs quickly, so just wait for dependent services
    machine.wait_for_unit("phpfpm-flyspray.service")
    machine.wait_for_unit("h2o.service")
    machine.wait_for_open_port(80)

    # Verify setup created the directories
    machine.succeed("test -d /var/lib/flyspray/cache")
    machine.succeed("test -d /var/lib/flyspray/attachments")
    machine.succeed("test -d /var/lib/flyspray/avatars")

    # Drive the installer through all of its screens like a browser would,
    # preserving the session cookie across steps.

    # The pre-installation check must list the state directories and the
    # config file (a symlink into the state directory) as writeable.
    preinstall = machine.succeed("curl -sfL -c /tmp/fs.cookies http://localhost/setup/")
    assert "Pre-Installation Check" in preinstall
    assert "Proceed to Database Setup" in preinstall

    dbform = machine.succeed(
        "curl -sfL -b /tmp/fs.cookies -c /tmp/fs.cookies -d action=database http://localhost/setup/index.php"
    )
    assert 'name="db_hostname"' in dbform

    # Submitting the database settings connects to PostgreSQL and runs the
    # schema migration which creates all the tables.
    adminform = machine.succeed(
        "curl -sfL -b /tmp/fs.cookies -c /tmp/fs.cookies"
        " -d action=administration"
        " -d db_type=pgsql"
        " -d db_hostname=localhost"
        " -d db_username=flyspray"
        " -d db_password="
        " -d db_name=flyspray"
        " -d db_prefix=flyspray_"
        " http://localhost/setup/index.php"
    )
    assert 'name="admin_username"' in adminform, "database setup failed: " + adminform

    # Submitting the admin settings writes flyspray.conf.php through the
    # symlink into the state directory and renames the seeded superuser.
    completion = machine.succeed(
        "curl -sfL -b /tmp/fs.cookies -c /tmp/fs.cookies"
        " -d action=complete"
        " -d db_type=pgsql"
        " -d db_hostname=localhost"
        " -d db_username=flyspray"
        " -d db_password="
        " -d db_name=flyspray"
        " -d db_prefix=flyspray_"
        " -d admin_username=admin"
        " -d admin_password=ChangeMe123"
        " -d admin_email=admin@example.com"
        " -d admin_realname=Administrator"
        " -d syntax_plugin=html"
        " -d reminder_daemon=0"
        " http://localhost/setup/index.php"
    )
    assert "Congratulations" in completion, "installer did not finish: " + completion
    assert "Administration Login Details" in completion
    # The config must have been written automatically, not offered for manual copying.
    assert "NOT writeable" not in completion

    machine.succeed("test -s /var/lib/flyspray/flyspray.conf.php")
    machine.succeed("""grep -q 'dbtype = "pgsql"' /var/lib/flyspray/flyspray.conf.php""")

    # The migration created the prefixed tables, seeded the default project,
    # and turned the seeded superuser into the admin account we submitted.
    machine.succeed(
        """sudo -u postgres psql -d flyspray -tAc "SELECT user_name FROM flyspray_users WHERE user_id = 1" | grep -qx admin"""
    )
    machine.succeed(
        """sudo -u postgres psql -d flyspray -tAc "SELECT project_id FROM flyspray_projects WHERE project_id = 1" | grep -qx 1"""
    )

    # The upgrader (migration screen) must load the config, connect to the
    # database, and report a fresh install as up to date.
    upgrade = machine.succeed("curl -sfL -b /tmp/fs.cookies http://localhost/setup/upgrade.php")
    assert "Precondition checks" in upgrade
    assert 'class="green">writeable' in upgrade
    assert 'class="green">OK' in upgrade
    assert "Apparently, an upgrade is not possible." in upgrade
    assert "No newer version" in upgrade

    # The installer now refuses to run again against the installed database.
    locked = machine.succeed("curl -sfL http://localhost/setup/")
    assert "Flyspray already installed" in locked

    # Test main page returns 200 and contains expected content
    response = machine.succeed("curl -sL -o /dev/null -w '%{http_code}' http://localhost/")
    assert response == "200", f"Expected 200, got {response}"

    page_content = machine.succeed("curl -sL http://localhost/")
    assert "Flyspray" in page_content, "Flyspray branding should be visible"
    # Packaged Flyspray keeps setup/ in the read-only store, so the main page
    # shows the post-install guidance; a broken database would have died
    # earlier with a connection error instead.
    assert "unable to connect to the database" not in page_content
  '';

  meta.maintainers = with lib.maintainers; [ toastal ];
}
