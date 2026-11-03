use snafu::Snafu;

#[derive(Debug, Snafu)]
#[snafu(visibility(pub(crate)))]
pub(crate) enum Error {
    #[snafu(display("cannot connect to the X display"))]
    Connect { source: x11rb::errors::ConnectError },

    #[snafu(display("no _XSETTINGS_S0 owner; no XSETTINGS manager is running"))]
    NoOwner,

    #[snafu(display("sending a request to the X server failed"))]
    SendRequest {
        request: &'static str,
        source: x11rb::errors::ConnectionError,
    },

    #[snafu(display("the X server rejected `{request}`"))]
    Reply {
        request: &'static str,
        source: x11rb::errors::ReplyError,
    },

    #[snafu(display("the existing XSETTINGS property is malformed"))]
    MalformedProperty,
}

pub(crate) type Result<T, E = Error> = std::result::Result<T, E>;
