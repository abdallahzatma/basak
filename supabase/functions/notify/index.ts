// بتبعت إشعارات «الباص تحرك» و«محطتك الجاية» عن طريق Firebase Cloud Messaging.
// السواق بيناديها برمز دخوله. حساب الخدمة تبع Firebase بيتحط كسر باسم
// FIREBASE_SERVICE_ACCOUNT (Supabase > Edge Functions > Secrets). بدونه ما بتعمل شي.
import { createClient } from "npm:@supabase/supabase-js@2";

type Account = { client_email: string; private_key: string; project_id: string };
type Message = { title: string; body: string; tokens: string[] };

const b64url = (data: ArrayBuffer | string) =>
  btoa(String.fromCharCode(...new Uint8Array(typeof data === "string" ? new TextEncoder().encode(data) : data)))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

let cached: { token: string; until: number } | null = null;

async function accessToken(account: Account): Promise<string> {
  if (cached && cached.until > Date.now()) return cached.token;
  const now = Math.floor(Date.now() / 1000);
  const unsigned = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" })) + "." + b64url(JSON.stringify({
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const pem = account.private_key.replace(/-----[^-]+-----|\s/g, "");
  const key = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${unsigned}.${b64url(signature)}`,
    }),
  });
  if (!res.ok) throw new Error(`google auth ${res.status}`);
  const json = await res.json();
  cached = { token: json.access_token, until: Date.now() + (json.expires_in - 60) * 1000 };
  return cached.token;
}

const PROJECT = "basak-50a42";

// فحص المفتاح من غير ما يطلع منه اشي: GET بيرجّع كلمة حالة بس، وما بيتبعت أي إشعار.
async function checkAccount(secret: string | undefined): Promise<string> {
  if (!secret) return "missing";
  let account: Account;
  try {
    account = JSON.parse(secret) as Account;
  } catch {
    return "not_json"; // بلا تفاصيل: رسالة الخطأ ممكن يكون فيها جزء من المفتاح.
  }
  if (!account?.client_email || !account.private_key || !account.project_id) return "not_service_account";
  if (account.project_id !== PROJECT) return "other_project";
  let auth: string;
  try {
    auth = await accessToken(account);
  } catch {
    return "google_rejected";
  }
  const res = await fetch(`https://fcm.googleapis.com/v1/projects/${PROJECT}/messages:send`, {
    method: "POST",
    headers: { Authorization: `Bearer ${auth}`, "Content-Type": "application/json" },
    body: JSON.stringify({ validate_only: true, message: { token: "check" } }),
  });
  // رمز وهمي: الرفض 400 أو 404 معناه إنو المفتاح مقبول وخدمة الإشعارات شغالة.
  return res.status === 400 || res.status === 404 ? "ok" : `fcm_${res.status}`;
}

Deno.serve(async (req) => {
  const reply = (body: unknown, status = 200) => Response.json(body, { status });
  const secret = Deno.env.get("FIREBASE_SERVICE_ACCOUNT");
  if (req.method === "GET") return reply({ firebase: await checkAccount(secret) });
  if (!secret) return reply({ skipped: "no firebase account" });
  // {cron:true}: العطلة و«ما بدأ». آمنة لأي حدا يناديها: كل تنبيه بينبعت مرة، وبس لما يصير وقته.
  const { token, cron } = await req.json().catch(() => ({}));
  if (!cron && typeof token !== "string") return reply({ error: "bad_input" }, 400);

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data, error } = cron ? await db.rpc("push_claim_cron") : await db.rpc("push_claim", { p_token: token });
  if (error) {
    const denied = error.message === "unauthorized";
    return reply({ error: denied ? "unauthorized" : "server" }, denied ? 401 : 500);
  }
  const messages = data as Message[];
  if (messages.length === 0) return reply({ sent: 0 });

  let account: Account;
  let auth: string;
  try {
    account = JSON.parse(secret) as Account;
    auth = await accessToken(account);
  } catch {
    return reply({ error: "firebase_account" }, 500);
  }
  let sent = 0;
  const failed: number[] = [];
  await Promise.all(messages.flatMap((m) =>
    m.tokens.map(async (to) => {
      const res = await fetch(`https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`, {
        method: "POST",
        headers: { Authorization: `Bearer ${auth}`, "Content-Type": "application/json" },
        body: JSON.stringify({
          message: {
            token: to,
            notification: { title: m.title, body: m.body },
            // إشعار قديم أكتر من 10 دقايق ما إله لزوم.
            android: { priority: "HIGH", ttl: "600s", notification: { channel_id: "bus_sound", sound: "bus_horn" } },
          },
        }),
      });
      if (res.ok) sent++;
      else {
        failed.push(res.status);
        if (res.status === 404) await db.rpc("push_forget", { p_fcm_token: to });
      }
    })
  ));
  // للتشخيص بسجل Supabase: أعداد وأرقام حالة بس، بدون رموز أو أسماء.
  console.log(JSON.stringify({ sent, failed }));
  return reply({ sent });
});
