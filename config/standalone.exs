# Akkoma configuration for running hugmesh-akkoma ON ITS OWN, without the rest of HugMesh
# (no Casdoor, no gateways, no Kubernetes). Everything instance-specific is read from
# the environment, so the same file serves compose/docker-compose.yml and any other
# container runner. Mount it at /etc/akkoma/config.exs with mode 0440 (the release
# refuses a config file that is world-readable or group-writable) and run the pod or
# container with group 1000.
#
# Required environment:
#   AKKOMA_HOST        the public host name, e.g. social.example.org
#   SECRET_KEY_BASE    64+ random characters      (openssl rand -base64 48)
#   SIGNING_SALT       8+ random characters       (openssl rand -base64 8)
#   DB_HOST DB_PASSWORD   PostgreSQL (user and database both "akkoma" unless DB_USER / DB_NAME are set)
# Optional:
#   AKKOMA_SCHEME      https (default) or http, for a local trial
#   AKKOMA_PORT        public port in the URL (default 443 for https, 80 for http)
#   AKKOMA_NAME, AKKOMA_EMAIL      instance name and contact address
#   AKKOMA_REGISTRATIONS_OPEN      "true" to allow open sign-up (default: closed)
#   AKKOMA_FEDERATING              "false" to turn federation off (a private or onion-only instance); default true
#   AKKOMA_SMTP_RELAY (+ _PORT _USER _PASSWORD _TLS _FROM)   outbound mail; unset = mail disabled
import Config

scheme = System.get_env("AKKOMA_SCHEME", "https")
host = System.get_env("AKKOMA_HOST") || raise "AKKOMA_HOST is not set"
port = String.to_integer(System.get_env("AKKOMA_PORT") || (if scheme == "https", do: "443", else: "80"))

config :pleroma, Pleroma.Web.Endpoint,
  url: [host: host, scheme: scheme, port: port],
  http: [ip: {0, 0, 0, 0}, port: 4000],
  secret_key_base: System.get_env("SECRET_KEY_BASE"),
  signing_salt: System.get_env("SIGNING_SALT")

config :pleroma, :instance,
  name: System.get_env("AKKOMA_NAME", "Akkoma"),
  email: System.get_env("AKKOMA_EMAIL", "admin@#{host}"),
  notify_email: System.get_env("AKKOMA_SMTP_FROM", "noreply@#{host}"),
  registrations_open: System.get_env("AKKOMA_REGISTRATIONS_OPEN", "false") == "true",
  federating: System.get_env("AKKOMA_FEDERATING", "true") == "true"

# `pleroma start` refuses to run without an uploads base_url. Uploads are served from
# the instance's own host; see README.md, "Media host", for the trade-off.
config :pleroma, Pleroma.Upload, base_url: "#{scheme}://#{host}#{if port in [80, 443], do: "", else: ":#{port}"}/media/"

config :pleroma, Pleroma.Repo,
  adapter: Ecto.Adapters.Postgres,
  username: System.get_env("DB_USER", "akkoma"),
  password: System.get_env("DB_PASSWORD"),
  database: System.get_env("DB_NAME", "akkoma"),
  hostname: System.get_env("DB_HOST")

config :pleroma, Pleroma.Mailer,
  enabled: System.get_env("AKKOMA_SMTP_RELAY", "") != "",
  adapter: Swoosh.Adapters.SMTP,
  relay: System.get_env("AKKOMA_SMTP_RELAY"),
  port: String.to_integer(System.get_env("AKKOMA_SMTP_PORT") || "587"),
  username: System.get_env("AKKOMA_SMTP_USER"),
  password: System.get_env("AKKOMA_SMTP_PASSWORD"),
  tls: String.to_atom(System.get_env("AKKOMA_SMTP_TLS") || "if_available"),
  auth: :always,
  retries: 2

# Single sign-on with any OpenID Connect provider (Keycloak, Authentik, Casdoor, Dex, Google, ...). Off unless
# AKKOMA_OIDC_ISSUER is set. Register the redirect URI  <instance URL>/oauth/oidcc/callback  at the provider.
#   AKKOMA_OIDC_ISSUER         the provider's issuer URL (its /.well-known/openid-configuration)
#   AKKOMA_OIDC_CLIENT_ID, AKKOMA_OIDC_CLIENT_SECRET
#   AKKOMA_OIDC_UID_CLAIM      claim that identifies the person (default sub: stable and always present;
#                              preferred_username is optional, Dex sends none, and a rename would orphan the account)
#   AKKOMA_OIDC_ALLOW_HTTP     "true" accepts an http:// issuer (oidcc refuses one otherwise); a local trial only
if (oidc_issuer = System.get_env("AKKOMA_OIDC_ISSUER")) not in [nil, ""] do
  oidc_issuer_worker =
    if System.get_env("AKKOMA_OIDC_ALLOW_HTTP") == "true",
      do: %{provider_configuration_opts: %{quirks: %{allow_unsafe_http: true}}},
      else: %{}

  config :ueberauth_oidcc, :issuers, [
    Map.merge(%{name: :hugmesh_oidc, issuer: oidc_issuer}, oidc_issuer_worker)
  ]

  config :ueberauth_oidcc, :providers,
    oidcc: [
      issuer: :hugmesh_oidc,
      client_id: System.get_env("AKKOMA_OIDC_CLIENT_ID") || raise("AKKOMA_OIDC_CLIENT_ID is not set"),
      client_secret: System.get_env("AKKOMA_OIDC_CLIENT_SECRET") || raise("AKKOMA_OIDC_CLIENT_SECRET is not set"),
      # Fixed, not derived from the request: Akkoma's providers carry callback_params: ["state"], so the
      # derived URI gains ?state=<the provider's state> on the callback and no longer matches the one the
      # authorize request sent; the provider then refuses the code exchange.
      redirect_uri:
        "#{scheme}://#{host}#{if port in [80, 443], do: "", else: ":#{port}"}/oauth/oidcc/callback",
      scopes: ["openid", "profile", "email"],
      userinfo: true,
      uid_field: System.get_env("AKKOMA_OIDC_UID_CLAIM", "sub")
    ]
else
  # The strategy is compiled in (OAUTH_CONSUMER_STRATEGIES at build time), so without this the sign-in page
  # would offer "Sign in with external provider" with no provider behind it.
  config :pleroma, :auth, oauth_consumer_strategies: []
end
