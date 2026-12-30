//! What protects a group against faults of the server, against changes that
//! cross each other, and against an admin who hides a second key. Runs the real
//! group service against a small group server on the loopback device.
//!
//! Keep this in its own integration-test binary: the API origin override is
//! process-wide. All tests here share one server and tell their groups apart
//! by ID.

use chacha20poly1305::aead::{Aead, KeyInit};
use chacha20poly1305::{ChaCha20Poly1305, Nonce};
use libsignal_protocol::IdentityKeyPair;
use prost::Message;
use rand::SeedableRng;
use rust_lib_twonly::api::proto::client::{self, EncryptedContent};
use rust_lib_twonly::api::proto::http_requests::{
    append_group_state, AppendGroupState, GroupState, UpdateGroupState,
};
use rust_lib_twonly::context::Context;
use rust_lib_twonly::database::app::AppDatabase;
use rust_lib_twonly::services::groups::GroupService;
use std::collections::HashMap;
use std::sync::{Arc, LazyLock, Mutex};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};

const ME: i64 = 42;
const ALICE: i64 = 7;
const BOB: i64 = 8;
const STATE_KEY: [u8; 32] = [19; 32];

/// What stands in front of the group: the server itself, or a proxy that
/// cannot reach it.
#[derive(Clone, Copy, PartialEq)]
enum Fault {
    None,
    Proxy(u16),
}

struct Remote {
    fault: Fault,
    /// `None` once the group does not exist.
    group: Option<GroupState>,
}

static GROUPS: LazyLock<Mutex<HashMap<String, Remote>>> = LazyLock::new(Mutex::default);

/// Starts the group server on its own runtime, so it outlives each test's.
static SERVER: LazyLock<()> = LazyLock::new(|| {
    let (ready, address) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap()
            .block_on(async move {
                let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
                ready.send(listener.local_addr().unwrap()).unwrap();
                loop {
                    let (socket, _) = listener.accept().await.unwrap();
                    tokio::spawn(serve(socket));
                }
            });
    });
    std::env::set_var(
        "TWONLY_TEST_API_ORIGIN",
        format!("http://{}", address.recv().unwrap()),
    );
});

async fn serve(mut socket: TcpStream) -> anyhow::Result<()> {
    let mut head = Vec::new();
    while !head.ends_with(b"\r\n\r\n") {
        head.push(socket.read_u8().await?);
    }
    let head = String::from_utf8(head)?;
    let length = head
        .lines()
        .filter_map(|line| line.split_once(':'))
        .find(|(name, _)| name.eq_ignore_ascii_case("content-length"))
        .map_or(Ok(0), |(_, value)| value.trim().parse::<usize>())?;
    let mut body = vec![0; length];
    socket.read_exact(&mut body).await?;

    let (status, header, body) = answer(head.lines().next().unwrap_or_default(), &body);
    let response = format!(
        "HTTP/1.1 {status} Answer\r\n{header}Content-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    );
    socket.write_all(response.as_bytes()).await?;
    socket.write_all(&body).await?;
    Ok(())
}

/// The rules of the v1 group server that matter here.
fn answer(request: &str, body: &[u8]) -> (u16, &'static str, Vec<u8>) {
    let mut groups = GROUPS.lock().unwrap();
    let path = request.split(' ').nth(1).unwrap_or_default();

    if path.starts_with("/api/group/challenge/") {
        return (200, "", vec![1; 32]);
    }

    if let Some(group_id) = path.strip_prefix("/api/group/state/") {
        if group_id != "append" {
            return match groups.get(group_id) {
                Some(Remote {
                    fault: Fault::Proxy(status),
                    ..
                }) => (*status, "", b"404 page not found\n".to_vec()),
                Some(Remote {
                    group: Some(group), ..
                }) => (200, "", group.encode_to_vec()),
                _ => (404, "X-Group-Unknown: 1\r\n", vec![]),
            };
        }

        let append = AppendGroupState::decode(body).unwrap();
        let group_id = &append.append_tbs.as_ref().unwrap().group_id;
        let group = groups.get_mut(group_id).unwrap().group.as_mut().unwrap();
        if append.version_id != group.version_id + 1 {
            return (409, "", vec![]);
        }
        group.version_id += 1;
        group.appended_group_states.push(append);
        return (200, "", vec![]);
    }

    if path == "/api/group/state" {
        let update = UpdateGroupState::decode(body).unwrap().update.unwrap();
        let Some(group) = groups
            .values_mut()
            .filter_map(|remote| remote.group.as_mut())
            .find(|group| group.admin_public_keys.contains(&update.public_key))
        else {
            return (400, "", vec![]);
        };
        if update.version_id != group.version_id + 1 {
            return (409, "", vec![]);
        }
        group.version_id = update.version_id;
        group.encrypted_group_state = update.encrypted_group_state;
        group.appended_group_states.clear();
        if let Some(key) = update.add_admin {
            if !group.admin_public_keys.contains(&key) {
                group.admin_public_keys.push(key);
            }
        }
        if let Some(key) = update.remove_admin {
            group.admin_public_keys.retain(|admin| *admin != key);
        }
        return (200, "", vec![]);
    }

    (503, "", vec![])
}

fn encrypt(message: &[u8]) -> Vec<u8> {
    let nonce = Nonce::try_from(&[3; 12][..]).unwrap();
    let mut sealed = ChaCha20Poly1305::new_from_slice(&STATE_KEY)
        .unwrap()
        .encrypt(&nonce, message)
        .unwrap();
    let mac = sealed.split_off(sealed.len() - 16);
    client::EncryptedGroupStateEnvelop {
        nonce: vec![3; 12],
        encrypted_group_state: sealed,
        mac,
    }
    .encode_to_vec()
}

fn decrypt(envelope: &[u8]) -> Vec<u8> {
    let envelope = client::EncryptedGroupStateEnvelop::decode(envelope).unwrap();
    let nonce = Nonce::try_from(envelope.nonce.as_slice()).unwrap();
    let sealed = [envelope.encrypted_group_state, envelope.mac].concat();
    ChaCha20Poly1305::new_from_slice(&STATE_KEY)
        .unwrap()
        .decrypt(&nonce, sealed.as_ref())
        .unwrap()
}

fn new_key() -> IdentityKeyPair {
    IdentityKeyPair::generate(&mut rand::rngs::StdRng::from_os_rng())
}

fn public(key: &IdentityKeyPair) -> Vec<u8> {
    key.identity_key().serialize().to_vec()
}

/// A group on the server, as the phones and servers of others left it.
struct RemoteGroup(&'static str);

impl RemoteGroup {
    fn new(
        group_id: &'static str, version_id: u64, members: &[i64], admins: &[i64],
        admin_keys: &[&IdentityKeyPair],
    ) -> Self {
        GROUPS.lock().unwrap().insert(
            group_id.into(),
            Remote {
                fault: Fault::None,
                group: Some(GroupState {
                    version_id,
                    encrypted_group_state: vec![],
                    appended_group_states: vec![],
                    admin_public_keys: admin_keys.iter().map(|key| public(key)).collect(),
                }),
            },
        );
        let group = Self(group_id);
        group.overwrite(version_id, members, admins);
        group
    }

    fn edit<R>(&self, edit: impl FnOnce(&mut Remote) -> R) -> R {
        edit(GROUPS.lock().unwrap().get_mut(self.0).unwrap())
    }

    /// An update as an older app writes it: departures are not looked at.
    fn overwrite(&self, version_id: u64, members: &[i64], admins: &[i64]) {
        let state = client::EncryptedGroupState {
            member_ids: members.to_vec(),
            admin_ids: admins.to_vec(),
            group_name: "Group".into(),
            ..Default::default()
        };
        self.edit(|remote| {
            let group = remote.group.as_mut().unwrap();
            group.version_id = version_id;
            group.encrypted_group_state = encrypt(&state.encode_to_vec());
            group.appended_group_states.clear();
        });
    }

    fn leave(&self, key: &IdentityKeyPair) {
        let tbs = append_group_state::AppendTbs {
            encrypted_group_state_append: encrypt(
                &client::EncryptedAppendedGroupState::default().encode_to_vec(),
            ),
            public_key: public(key),
            group_id: self.0.into(),
            nonce: vec![1; 32],
        };
        let signature = key
            .private_key()
            .calculate_signature(&tbs.encode_to_vec(), &mut rand::rngs::StdRng::from_os_rng())
            .unwrap()
            .into_vec();
        self.edit(|remote| {
            let group = remote.group.as_mut().unwrap();
            group.version_id += 1;
            group.appended_group_states.push(AppendGroupState {
                signature,
                append_tbs: Some(tbs),
                version_id: group.version_id,
            });
        });
    }

    /// The members the last written list names, without looking at departures.
    fn written_members(&self) -> Vec<i64> {
        let state =
            self.edit(|remote| remote.group.as_ref().unwrap().encrypted_group_state.clone());
        client::EncryptedGroupState::decode(decrypt(&state).as_slice())
            .unwrap()
            .member_ids
    }

    fn version(&self) -> u64 {
        self.edit(|remote| remote.group.as_ref().unwrap().version_id)
    }

    fn departures(&self) -> usize {
        self.edit(|remote| remote.group.as_ref().unwrap().appended_group_states.len())
    }

    fn has_admin(&self, key: &IdentityKeyPair) -> bool {
        self.edit(|remote| {
            let keys = &remote.group.as_ref().unwrap().admin_public_keys;
            keys.contains(&public(key))
        })
    }
}

/// This phone: it is `ME` and has `ALICE` and `BOB` as contacts.
struct Phone {
    ctx: Arc<Context>,
    database: Arc<AppDatabase>,
    key: IdentityKeyPair,
    _directory: tempfile::TempDir,
}

impl Phone {
    async fn new() -> anyhow::Result<Self> {
        LazyLock::force(&SERVER);
        let directory = tempfile::tempdir()?;
        let settings = directory.path().join("data/keyvalue");
        std::fs::create_dir_all(&settings)?;
        std::fs::write(
            settings.join("user.json"),
            serde_json::to_vec(&rust_lib_twonly::user_config::UserConfig {
                user_id: ME,
                username: "me".into(),
                is_user_discovery_enabled: false,
                ..Default::default()
            })?,
        )?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        rust_lib_twonly::api::ApiRuntime::close(&ctx).await?;
        ctx.inject_test_user_id(ME).await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::raw_sql(
            "INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'alice', 1), (8, 'bob', \
             1)",
        )
        .execute(&database.pool)
        .await?;
        Ok(Self {
            ctx,
            database,
            key: new_key(),
            _directory: directory,
        })
    }

    fn service(&self) -> GroupService {
        GroupService::new(&self.ctx)
    }

    /// Stores the group as this phone last saw it.
    async fn knows(
        &self, group: &RemoteGroup, version: i64, members: &[(i64, &str, Option<&IdentityKeyPair>)],
    ) -> anyhow::Result<()> {
        sqlx::query(
            "INSERT INTO groups(group_id, group_name, state_encryption_key, my_group_private_key, \
             state_version_id, joined_group) VALUES (?, 'Group', ?, ?, ?, 1)",
        )
        .bind(group.0)
        .bind(STATE_KEY.to_vec())
        .bind(self.key.serialize().to_vec())
        .bind(version)
        .execute(&self.database.pool)
        .await?;
        for (contact_id, member_state, key) in members {
            sqlx::query(
                "INSERT INTO group_members(group_id, contact_id, member_state, group_public_key) \
                 VALUES (?, ?, ?, ?)",
            )
            .bind(group.0)
            .bind(contact_id)
            .bind(member_state)
            .bind(key.map(public))
            .execute(&self.database.pool)
            .await?;
        }
        Ok(())
    }

    async fn sql(&self, statement: &'static str, group: &RemoteGroup) -> anyhow::Result<()> {
        sqlx::query(statement)
            .bind(group.0)
            .execute(&self.database.pool)
            .await?;
        Ok(())
    }

    async fn number(&self, statement: &'static str, group: &RemoteGroup) -> anyhow::Result<i64> {
        Ok(sqlx::query_scalar(statement)
            .bind(group.0)
            .fetch_one(&self.database.pool)
            .await?)
    }

    async fn has_left(&self, group: &RemoteGroup) -> anyhow::Result<bool> {
        Ok(self
            .number("SELECT left_group FROM groups WHERE group_id = ?", group)
            .await?
            != 0)
    }

    async fn queue(
        &self, receipt_id: &str, contact_id: i64, content: EncryptedContent,
    ) -> anyhow::Result<()> {
        let message = client::Message {
            encrypted_content: Some(content.encode_to_vec()),
            ..Default::default()
        };
        sqlx::query("INSERT INTO receipts(receipt_id, contact_id, message) VALUES (?, ?, ?)")
            .bind(receipt_id)
            .bind(contact_id)
            .bind(message.encode_to_vec())
            .execute(&self.database.pool)
            .await?;
        Ok(())
    }

    async fn is_queued(&self, receipt_id: &str) -> anyhow::Result<bool> {
        Ok(
            sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM receipts WHERE receipt_id = ?")
                .bind(receipt_id)
                .fetch_one(&self.database.pool)
                .await?
                != 0,
        )
    }
}

/// The proxy answers `404` while the server restarts. Apps took that for the
/// end of the group and marked it as left for good.
#[tokio::test(flavor = "multi_thread")]
async fn only_the_server_itself_can_end_a_group() -> anyhow::Result<()> {
    let phone = Phone::new().await?;
    let alice = new_key();
    let group = RemoteGroup::new("proxy", 2, &[ME, ALICE], &[ALICE], &[&alice]);
    phone
        .knows(&group, 1, &[(ALICE, "admin", Some(&alice))])
        .await?;

    for status in [404, 502, 503] {
        group.edit(|remote| remote.fault = Fault::Proxy(status));
        assert!(phone
            .service()
            .fetch_group_state(group.0.into())
            .await
            .is_err());
        assert!(!phone.has_left(&group).await?, "{status}");
    }

    // The next connection asks again, and only until there is an answer.
    group.edit(|remote| remote.fault = Fault::None);
    phone.service().on_connected().await?;
    let version = "SELECT state_version_id FROM groups WHERE group_id = ?";
    assert_eq!(phone.number(version, &group).await?, 2);
    group.overwrite(3, &[ME, ALICE], &[ALICE]);
    phone.service().on_connected().await?;
    assert_eq!(phone.number(version, &group).await?, 2);

    group.edit(|remote| remote.group = None);
    phone.service().fetch_group_state(group.0.into()).await?;
    assert!(phone.has_left(&group).await?);
    Ok(())
}

/// Groups that an earlier version marked as left are checked once. What the
/// person left on purpose stays left.
#[tokio::test(flavor = "multi_thread")]
async fn groups_lost_to_a_fault_come_back_and_left_ones_do_not() -> anyhow::Result<()> {
    let phone = Phone::new().await?;
    let alice = new_key();
    let members = [ME, ALICE];
    let known = [(ALICE, "admin", Some(&alice))];
    let lost = RemoteGroup::new("lost", 2, &members, &[ALICE], &[&alice]);
    let left = RemoteGroup::new("left", 2, &members, &[ALICE], &[&alice]);
    let left_as_admin = RemoteGroup::new("left-admin", 2, &members, &[ALICE], &[&alice]);
    let rejoined = RemoteGroup::new("rejoined", 2, &members, &[ALICE], &[&alice]);
    for group in [&lost, &left, &left_as_admin, &rejoined] {
        phone.knows(group, 1, &known).await?;
        phone
            .sql(
                "UPDATE groups SET left_group = 1, refresh_pending = 1 WHERE group_id = ?",
                group,
            )
            .await?;
    }
    phone
        .sql(
            "INSERT INTO group_histories(group_history_id, group_id, type, action_at)
             VALUES ('1', ?, 'leftGroup', 10)",
            &left,
        )
        .await?;
    phone
        .sql(
            "INSERT INTO group_histories(group_history_id, group_id, type, affected_contact_id, \
             action_at) VALUES ('2', ?, 'removedMember', 42, 10)",
            &left_as_admin,
        )
        .await?;
    phone
        .sql(
            "INSERT INTO group_histories(group_history_id, group_id, type, contact_id, action_at)
             SELECT '3', group_id, 'leftGroup', NULL, 10 FROM groups WHERE group_id = ?1
             UNION ALL SELECT '4', ?1, 'addMember', 7, 11",
            &rejoined,
        )
        .await?;

    // Not answered yet: tried again with the next connection.
    lost.edit(|remote| remote.fault = Fault::Proxy(404));
    phone.service().on_connected().await?;
    assert!(phone.has_left(&lost).await?);
    lost.edit(|remote| remote.fault = Fault::None);
    phone.service().on_connected().await?;

    assert!(!phone.has_left(&lost).await?);
    assert!(phone.has_left(&left).await?);
    assert!(phone.has_left(&left_as_admin).await?);
    assert!(!phone.has_left(&rejoined).await?);
    let pending = "SELECT COUNT(*) FROM groups WHERE refresh_pending != 0 OR group_id = ?";
    let none = RemoteGroup("no such group");
    assert_eq!(phone.number(pending, &none).await?, 0);
    Ok(())
}

/// A change replaces the whole list, and with it the departures that wait
/// next to it. Whoever had just left was back.
#[tokio::test(flavor = "multi_thread")]
async fn a_change_does_not_bring_back_somebody_who_just_left() -> anyhow::Result<()> {
    let phone = Phone::new().await?;
    let (alice, bob) = (new_key(), new_key());
    let group = RemoteGroup::new("crossed", 1, &[ME, ALICE, BOB], &[ME], &[&phone.key]);
    let known = [(ALICE, "normal", Some(&alice)), (BOB, "normal", Some(&bob))];
    phone.knows(&group, 1, &known).await?;

    group.leave(&bob);
    phone
        .service()
        .update_group_name(group.0.into(), "Renamed".into())
        .await?;

    assert_eq!(group.written_members(), [ME, ALICE]);
    Ok(())
}

/// The key somebody left with may never have arrived. Their goodbye names the
/// version of their departure, and so tells whose it is.
#[tokio::test(flavor = "multi_thread")]
async fn a_goodbye_tells_whose_departure_it_is() -> anyhow::Result<()> {
    let phone = Phone::new().await?;
    let (alice, bob) = (new_key(), new_key());
    let group = RemoteGroup::new("goodbye", 5, &[ME, ALICE, BOB], &[ME], &[&phone.key]);
    let known = [(ALICE, "normal", None), (BOB, "normal", None)];
    phone.knows(&group, 5, &known).await?;

    group.leave(&alice);
    group.leave(&bob);
    phone
        .sql(
            "UPDATE group_members SET left_in_version = 7 WHERE group_id = ? AND contact_id = 8",
            &group,
        )
        .await?;
    phone
        .service()
        .update_group_name(group.0.into(), "Renamed".into())
        .await?;

    // Nothing says who the first one was.
    assert_eq!(group.written_members(), [ME, ALICE]);

    // A goodbye from before the list was written counts for nothing: Bob may
    // have been added again since.
    group.overwrite(9, &[ME, ALICE, BOB], &[ME]);
    group.leave(&alice);
    phone
        .service()
        .update_group_name(group.0.into(), "Again".into())
        .await?;
    assert_eq!(group.written_members(), [ME, ALICE, BOB]);
    Ok(())
}

/// An older app that overwrites a departure lists the person again. Their own
/// phone knows better.
#[tokio::test(flavor = "multi_thread")]
async fn whoever_left_stays_out_until_somebody_adds_them() -> anyhow::Result<()> {
    let phone = Phone::new().await?;
    let alice = new_key();
    let group = RemoteGroup::new("overwritten", 1, &[ME, ALICE], &[ALICE], &[&alice]);
    phone
        .knows(&group, 1, &[(ALICE, "admin", Some(&alice))])
        .await?;

    let service = phone.service();
    service.leave_group(group.0.into()).await?;
    assert_eq!((group.version(), group.departures()), (2, 1));
    assert!(phone.has_left(&group).await?);

    service.fetch_group_state(group.0.into()).await?;
    group.overwrite(3, &[ME, ALICE], &[ALICE]);
    service.fetch_group_state(group.0.into()).await?;
    assert!(phone.has_left(&group).await?);

    // A repair of the group that lists them makes the phone leave again, once.
    for _ in 0..2 {
        service.leave_again(group.0.into()).await?;
        assert_eq!((group.version(), group.departures()), (4, 1));
    }

    // Once a list without them was read, a later one that names them is new.
    group.overwrite(5, &[ALICE], &[ALICE]);
    service.leave_again(group.0.into()).await?;
    assert_eq!(group.departures(), 0);
    assert!(phone.has_left(&group).await?);
    group.overwrite(6, &[ME, ALICE], &[ALICE]);
    service.fetch_group_state(group.0.into()).await?;
    assert!(!phone.has_left(&group).await?);
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn nothing_that_waits_is_sent_to_somebody_who_was_removed() -> anyhow::Result<()> {
    let phone = Phone::new().await?;
    let alice = new_key();
    let group = RemoteGroup::new("removed", 2, &[ME, ALICE], &[ALICE], &[&alice]);
    let known = [(ALICE, "admin", Some(&alice)), (BOB, "normal", None)];
    phone.knows(&group, 1, &known).await?;

    let text = |group_id: &str| EncryptedContent {
        group_id: Some(group_id.into()),
        text_message: Some(client::encrypted_content::TextMessage {
            text: "hello".into(),
            ..Default::default()
        }),
        ..Default::default()
    };
    let edit = |r#type| EncryptedContent {
        group_id: Some(group.0.into()),
        message_update: Some(client::encrypted_content::MessageUpdate {
            r#type,
            ..Default::default()
        }),
        ..Default::default()
    };
    use client::encrypted_content::message_update::Type;
    let notice = EncryptedContent {
        group_id: Some(group.0.into()),
        group_update: Some(client::encrypted_content::GroupUpdate {
            group_action_type: "removedMember".into(),
            ..Default::default()
        }),
        ..Default::default()
    };
    phone.queue("text", BOB, text(group.0)).await?;
    phone
        .queue("edit", BOB, edit(Type::EditText as i32))
        .await?;
    phone
        .queue("delete", BOB, edit(Type::Delete as i32))
        .await?;
    phone.queue("notice", BOB, notice).await?;
    phone.queue("other chat", BOB, text("other")).await?;
    phone.queue("still member", ALICE, text(group.0)).await?;

    phone.service().fetch_group_state(group.0.into()).await?;

    for receipt in ["text", "edit"] {
        assert!(!phone.is_queued(receipt).await?, "{receipt}");
    }
    // He learns that he is out, and a deleted message still disappears.
    for receipt in ["delete", "notice", "other chat", "still member"] {
        assert!(phone.is_queued(receipt).await?, "{receipt}");
    }
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn a_hidden_admin_key_is_noticed_and_can_be_removed() -> anyhow::Result<()> {
    let phone = Phone::new().await?;
    let (alice, hidden, second) = (new_key(), new_key(), new_key());
    let group = RemoteGroup::new("hidden", 2, &[ME, ALICE, BOB], &[ME, ALICE], &[]);
    let known = [
        (ALICE, "admin", Some(&alice)),
        (BOB, "normal", Some(&second)),
    ];
    phone.knows(&group, 1, &known).await?;
    let service = phone.service();
    let register = |keys: &[&IdentityKeyPair]| {
        let keys = keys.iter().map(|key| public(key)).collect();
        group.edit(|remote| remote.group.as_mut().unwrap().admin_public_keys = keys);
    };
    let unknown = async || {
        service.fetch_group_state(group.0.into()).await?;
        service.unknown_admin_keys(group.0).await
    };
    let entries =
        "SELECT COUNT(*) FROM group_histories WHERE group_id = ? AND type = 'unknownAdminKey'";

    // An older server names no keys, and all of them belong to an admin.
    assert_eq!(unknown().await?, 0);
    register(&[&phone.key, &alice]);
    assert_eq!(unknown().await?, 0);
    assert_eq!(phone.number(entries, &group).await?, 0);

    // Also a member's key counts as hidden while the list names no admin.
    register(&[&phone.key, &alice, &hidden, &second]);
    assert_eq!(unknown().await?, 2);
    assert_eq!(unknown().await?, 2);
    assert_eq!(phone.number(entries, &group).await?, 1);

    assert!(service.remove_unknown_admin_keys(group.0.into()).await?);
    assert!(!group.has_admin(&hidden) && !group.has_admin(&second));
    assert!(group.has_admin(&phone.key) && group.has_admin(&alice));
    assert_eq!(service.unknown_admin_keys(group.0).await?, 0);
    assert_eq!(group.written_members(), [ME, ALICE, BOB]);
    Ok(())
}

/// An admin whose key has not arrived is no reason for a warning.
#[tokio::test(flavor = "multi_thread")]
async fn a_key_that_may_belong_to_a_visible_admin_is_no_hidden_one() -> anyhow::Result<()> {
    let phone = Phone::new().await?;
    let (alice, hidden) = (new_key(), new_key());
    let group = RemoteGroup::new(
        "missing",
        2,
        &[ME, ALICE],
        &[ME, ALICE],
        &[&phone.key, &alice],
    );
    phone.knows(&group, 1, &[(ALICE, "admin", None)]).await?;
    let service = phone.service();

    service.fetch_group_state(group.0.into()).await?;
    assert_eq!(service.unknown_admin_keys(group.0).await?, 0);

    // More keys than admins: one of them is hidden, but nobody can say which.
    group.edit(|remote| {
        let keys = &mut remote.group.as_mut().unwrap().admin_public_keys;
        keys.push(public(&hidden));
    });
    service.fetch_group_state(group.0.into()).await?;
    assert_eq!(service.unknown_admin_keys(group.0).await?, 1);
    assert!(!service.remove_unknown_admin_keys(group.0.into()).await?);
    assert!(group.has_admin(&alice));
    Ok(())
}

/// A restored phone signs with a key the server does not know. Another admin's
/// phone registers it in place of the old one.
#[tokio::test(flavor = "multi_thread")]
async fn a_restored_admin_can_change_the_group_again() -> anyhow::Result<()> {
    let phone = Phone::new().await?;
    let (old, restored) = (new_key(), new_key());
    let admins = [ME, ALICE];
    let group = RemoteGroup::new("restored", 2, &admins, &admins, &[&phone.key, &old]);
    phone
        .knows(&group, 1, &[(ALICE, "admin", Some(&restored))])
        .await?;

    let service = phone.service();
    service.fetch_group_state(group.0.into()).await?;
    assert!(group.has_admin(&restored));
    assert!(!group.has_admin(&old));
    assert_eq!(group.written_members(), admins);
    assert_eq!(group.version(), 3);

    // Nothing is left to repair, and nobody is warned.
    service.fetch_group_state(group.0.into()).await?;
    assert_eq!(group.version(), 3);
    assert_eq!(service.unknown_admin_keys(group.0).await?, 0);
    Ok(())
}
