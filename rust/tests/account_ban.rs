//! A banned account against a loopback WebSocket fixture.
//!
//! Keep this in its own integration-test binary: the API origin
//! override is process-wide.

use futures_util::{SinkExt, StreamExt};
use prost::Message;
use rust_lib_twonly::api::proto::{client_to_server, error, server_to_client};
use rust_lib_twonly::api::ApiRuntime;
use rust_lib_twonly::bridge::api::ApiConnectionState;
use rust_lib_twonly::context::Context;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::Duration;
use stream_tungstenite::tokio_tungstenite::{accept_async, tungstenite};
use tokio::net::{TcpListener, TcpStream};
use tokio::time::timeout;

#[derive(Clone, Default)]
struct Server {
    banned: Arc<AtomicBool>,
    logins: Arc<AtomicUsize>,
}

impl Server {
    async fn serve(self, socket: TcpStream) -> anyhow::Result<()> {
        use server_to_client::response::{ok, Ok as OkResponse, Response};

        let mut socket = accept_async(socket).await?;
        while let Some(message) = socket.next().await {
            let message = message?;
            if !message.is_binary() {
                continue;
            }
            let request = client_to_server::ClientToServer::decode(message.into_data())?;
            let Some(client_to_server::client_to_server::V::V0(request)) = request.v else {
                continue;
            };
            let value = match request.kind {
                Some(client_to_server::v0::Kind::Handshake(_)) => {
                    self.logins.fetch_add(1, Ordering::SeqCst);
                    if self.banned.load(Ordering::SeqCst) {
                        Response::Error(error::ErrorCode::AccountBanned as i32)
                    } else {
                        Response::Ok(OkResponse {
                            ok: Some(ok::Ok::Authenticated(
                                server_to_client::response::Authenticated {
                                    plan: "Free".into(),
                                    ..Default::default()
                                },
                            )),
                        })
                    }
                }
                Some(client_to_server::v0::Kind::Applicationdata(_)) => Response::Ok(OkResponse {
                    ok: Some(ok::Ok::None(true)),
                }),
                _ => continue,
            };
            let response = server_to_client::ServerToClient {
                v: Some(server_to_client::server_to_client::V::V0(
                    server_to_client::V0 {
                        seq: request.seq,
                        kind: Some(server_to_client::v0::Kind::Response(
                            server_to_client::Response {
                                response: Some(value),
                            },
                        )),
                    },
                )),
            };
            socket
                .send(tungstenite::Message::Binary(
                    response.encode_to_vec().into(),
                ))
                .await?;
        }
        Ok(())
    }

    fn logins(&self) -> usize {
        self.logins.load(Ordering::SeqCst)
    }

    async fn wait_for_login(&self, number: usize) -> anyhow::Result<()> {
        timeout(Duration::from_secs(20), async {
            while self.logins() < number {
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
        })
        .await?;
        Ok(())
    }
}

async fn wait_for(ctx: &Arc<Context>, state: ApiConnectionState) -> anyhow::Result<()> {
    timeout(Duration::from_secs(20), async {
        while ApiRuntime::connection_state(ctx).await? != state {
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
        anyhow::Ok(())
    })
    .await?
}

#[tokio::test(flavor = "multi_thread")]
async fn a_banned_account_looks_offline_until_the_ban_ends() -> anyhow::Result<()> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    std::env::set_var(
        "TWONLY_TEST_API_ORIGIN",
        format!("http://{}", listener.local_addr()?),
    );
    let server = Server::default();
    let accepting = server.clone();
    tokio::spawn(async move {
        while let Ok((socket, _)) = listener.accept().await {
            tokio::spawn(accepting.clone().serve(socket));
        }
    });

    let directory = tempfile::tempdir()?;
    let ctx = Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
        .await?;
    wait_for(&ctx, ApiConnectionState::Connected).await?;
    ApiRuntime::close(&ctx).await?;
    let settings = directory.path().join("data/keyvalue");
    std::fs::create_dir_all(&settings)?;
    std::fs::write(
        settings.join("user.json"),
        serde_json::to_vec(&rust_lib_twonly::user_config::UserConfig {
            user_id: 42,
            username: "local".into(),
            is_user_discovery_enabled: false,
            ..Default::default()
        })?,
    )?;
    ctx.inject_test_user_id(42).await?;

    server.banned.store(true, Ordering::SeqCst);
    ApiRuntime::connect(&ctx).await?;

    // The app neither gives up nor says why: it keeps trying, as if the server
    // could not be reached.
    timeout(Duration::from_secs(20), server.wait_for_login(2)).await??;
    assert_ne!(
        ApiRuntime::connection_state(&ctx).await?,
        ApiConnectionState::PermanentlyRejected
    );

    // So the end of the ban needs nothing from the user either.
    server.banned.store(false, Ordering::SeqCst);
    wait_for(&ctx, ApiConnectionState::Authenticated).await?;

    ApiRuntime::close(&ctx).await?;
    Ok(())
}
