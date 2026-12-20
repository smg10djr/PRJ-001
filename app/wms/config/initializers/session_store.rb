# Cookie session for the browser screens only (/ui). The API controllers are ActionController::API and have no
# session. Explicit attributes (IN04-U08): HttpOnly and SameSite=Lax. No Secure flag: the dev login cannot boot
# in production, and the screens are served over plain HTTP on the local machine.
Rails.application.config.session_store :cookie_store, key: "_wms_session", httponly: true, same_site: :lax
