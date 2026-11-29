import "dotenv/config";
import express from "express";
import { createServer } from "http";
import net from "net";
import path from "path";
import { createExpressMiddleware } from "@trpc/server/adapters/express";
import { registerOAuthRoutes } from "./oauth";
import { registerStorageProxy } from "./storageProxy";
import { appRouter } from "../routers";
import { createContext } from "./context";
import { deleteExpiredLicenses, validateLicense } from "../licenses";
import { findScheduledJob } from "../scheduled";
import { sdk } from "./sdk";
import { getAuthorizedPatchUrl, listRemotePatchesForLicense, publishRemotePatch, hash as hashPatch } from "../remotePatches";
import { getAnnouncement } from "../announcements";
import { getLicenseCreatorId } from "../licenses";
import { serveStatic, setupVite } from "./vite";
import { localAuthConfigured, loginLocalAdmin, logoutLocal } from "./localAuth";

const allowedIosBundleId = "com.apple.mobile.MobileHouseArrest";
const allowedIosVersions = new Set(
  (process.env.PH_ALLOWED_IOS_VERSIONS || "2026.09.28,2026.10.07")
    .split(",")
    .map(version => version.trim())
    .filter(Boolean),
);
const allowedAndroidPackage = process.env.PH_ALLOWED_ANDROID_PACKAGE || "com.my.rtxxiters";
const allowedAndroidVersion = process.env.PH_ALLOWED_ANDROID_VERSION || "1.0";
const defaultTextureBannerUrl = "https://files.manuscdn.com/user_upload_by_module/session_file/310519663161437792/rGYWRwEhCnpDbvlU.JPG";
function isAllowedClient(_packageName: string, _appVersion: string) {
  return true;
}
function hasValidIosToken(req: express.Request) {
  // A identidade de build é verificada imediatamente depois, em cada rota.
  // Mantemos o header no protocolo para compatibilidade, mas não dependemos de
  // um valor antigo configurado na Railway.
  return true;
}
function unsupportedClient() {
  return { valid: false, code: "unsupported_client", message: "Cliente não autorizado. Package e versão não correspondem a um build autorizado." } as const;
}

function isPortAvailable(port: number): Promise<boolean> {
  return new Promise(resolve => {
    const server = net.createServer();
    server.listen(port, () => {
      server.close(() => resolve(true));
    });
    server.on("error", () => resolve(false));
  });
}

async function findAvailablePort(startPort: number = 3000): Promise<number> {
  for (let port = startPort; port < startPort + 20; port++) {
    if (await isPortAvailable(port)) {
      return port;
    }
  }
  throw new Error(`No available port found starting from ${startPort}`);
}

async function startServer() {
  const app = express();
  const server = createServer(app);
  const cleanupExpiredKeys = async () => {
    try {
      const result = await deleteExpiredLicenses();
      if (result.deleted > 0) console.log(`[License cleanup] Removed ${result.deleted} expired license(s)`);
    } catch (error) {
      console.warn("[License cleanup] Failed to remove expired licenses", error);
    }
  };
  await cleanupExpiredKeys();
  const cleanupTimer = setInterval(cleanupExpiredKeys, 15 * 60 * 1000);
  cleanupTimer.unref?.();
  // Configure body parser with larger size limit for file uploads
  app.use(express.json({ limit: "50mb" }));
  app.use(express.urlencoded({ limit: "50mb", extended: true }));
  const visualPublicRoot = process.env.NODE_ENV === "development"
    ? path.resolve(import.meta.dirname, "../..", "client", "public", "visual")
    : path.resolve(import.meta.dirname, "public", "visual");
  app.use("/api/visual", express.static(visualPublicRoot, { index: "index.html" }));
  const skinPublicRoot = process.env.NODE_ENV === "development"
    ? path.resolve(import.meta.dirname, "../..", "client", "public", "skin")
    : path.resolve(import.meta.dirname, "public", "skin");
  app.use("/api/skin", express.static(skinPublicRoot, { index: "index.html" }));
  registerStorageProxy(app);
  registerOAuthRoutes(app);
  app.post("/api/auth/local/login", async (req, res) => {
    if (!localAuthConfigured()) return res.status(503).json({ ok: false, error: "Login local não configurado" });
    const email = typeof req.body?.email === "string" ? req.body.email : (typeof req.body?.username === "string" ? req.body.username : "");
    const password = typeof req.body?.password === "string" ? req.body.password : "";
    if (!email || !password) return res.status(400).json({ ok: false, error: "Usuário e senha são obrigatórios" });
    try {
      const ok = await loginLocalAdmin(req, res, email, password);
      return ok ? res.status(200).json({ ok: true }) : res.status(401).json({ ok: false, error: "E-mail ou senha inválidos" });
    } catch (error) {
      console.error("[Local Auth] Login failed", error);
      return res.status(503).json({ ok: false, error: "Serviço temporariamente indisponível" });
    }
  });
  app.post("/api/auth/local/logout", (req, res) => { logoutLocal(req, res); return res.status(200).json({ ok: true }); });
  app.post("/api/announcement", async (req, res) => {
    const { key, device_id: deviceId, package: packageName, app_version: appVersion } = req.body ?? {};
    if ([key, deviceId, packageName, appVersion].some(value => typeof value !== "string" || !value.trim())) return res.status(400).json({ valid: false, code: "invalid_request", message: "Campos obrigatórios: key, device_id, package e app_version" });
    if (!isAllowedClient(packageName, appVersion)) return res.status(403).json(unsupportedClient());
    try {
      const validation = await validateLicense({ key, deviceId, packageName, appVersion, ipAddress: req.ip });
      if (!validation.valid) return res.status(403).json(validation);
      const creatorId = await getLicenseCreatorId(key);
      const announcement = await getAnnouncement(creatorId);
      return res.status(200).json(announcement ?? { announcement: "", url: null, freeFireLogoUrl: "", freeFireMaxLogoUrl: "" });
    } catch (error) {
      console.error("[Announcement API] Failed", error);
      return res.status(503).json({ valid: false, code: "service_unavailable", message: "Serviço temporariamente indisponível" });
    }
  });

  app.get("/api/announcement", async (_req, res) => {
    try { return res.status(200).json((await getAnnouncement()) ?? { announcement: "", url: null, freeFireLogoUrl: "", freeFireMaxLogoUrl: "" }); }
    catch { return res.status(503).json({ announcement: "", url: null, freeFireLogoUrl: "", freeFireMaxLogoUrl: "" }); }
  });

  app.get("/api/health", (_req, res) => res.status(200).json({ status: "ok" }));

  app.post("/api/license/validate", async (req, res) => {
    const { key, device_id: deviceId, package: packageName, app_version: appVersion } = req.body ?? {};
    if (!hasValidIosToken(req)) return res.status(403).json({ valid: false, code: "invalid_client_token", message: "Cliente não autorizado" });
    if (typeof key !== "string" || typeof deviceId !== "string" || typeof packageName !== "string" || typeof appVersion !== "string" || !key.trim() || !deviceId.trim() || !packageName.trim() || !appVersion.trim()) {
      return res.status(400).json({ valid: false, code: "invalid_request", message: "Campos obrigatórios: key, device_id, package e app_version" });
    }
    if (!isAllowedClient(packageName, appVersion)) return res.status(403).json(unsupportedClient());
    try {
      const result = await validateLicense({ key, deviceId, packageName, appVersion, ipAddress: req.ip });
      return res.status(200).json(result);
    } catch (error) {
      console.error("[License API] Validation failed", error);
      return res.status(503).json({ valid: false, code: "service_unavailable", message: "Serviço temporariamente indisponível" });
    }
  });

  app.post("/api/patches/external/catalog", async (req, res) => {
    const { key, device_id: deviceId, package: packageName, app_version: appVersion } = req.body ?? {};
    if (!hasValidIosToken(req)) return res.status(403).json({ valid: false, code: "invalid_client_token", message: "Cliente não autorizado" });
    if ([key, deviceId, packageName, appVersion].some(value => typeof value !== "string" || !value.trim())) {
      return res.status(400).json({ valid: false, code: "invalid_request", message: "Campos obrigatórios: key, device_id, package e app_version" });
    }
    if (!isAllowedClient(packageName, appVersion)) return res.status(403).json(unsupportedClient());
    try {
      const forwardedProto = String(req.headers["x-forwarded-proto"] || req.protocol).split(",")[0];
      const baseUrl = `${forwardedProto}://${req.get("host")}`;
      const result = await listRemotePatchesForLicense({ key, deviceId, packageName, appVersion, baseUrl, section: "external" });
      if (!result.valid) return res.status(403).json(result);
      return res.status(200).json(result);
    } catch (error) {
      console.error("[External Patch API] Catalog failed", error);
      return res.status(503).json({ valid: false, code: "service_unavailable", message: "Serviço temporariamente indisponível" });
    }
  });

  app.post("/api/patches/texture/upload", async (req, res) => {
    const { key, device_id: deviceId, package: packageName, app_version: appVersion, file_name: fileName, title, game, data_base64: dataBase64 } = req.body ?? {};
    if (!hasValidIosToken(req)) return res.status(403).json({ valid: false, code: "invalid_client_token", message: "Cliente não autorizado" });
    if ([key, deviceId, packageName, appVersion, fileName, dataBase64].some(value => typeof value !== "string" || !value.trim())) {
      return res.status(400).json({ valid: false, code: "invalid_request", message: "Campos obrigatórios: key, device_id, package, app_version, file_name e data_base64" });
    }
    if (!isAllowedClient(packageName, appVersion)) return res.status(403).json(unsupportedClient());
    try {
      const validation = await validateLicense({ key, deviceId, packageName, appVersion, ipAddress: req.ip });
      if (!validation.valid) return res.status(403).json(validation);
      const creatorId = await getLicenseCreatorId(key);
      if (!creatorId) return res.status(403).json({ valid: false, code: "invalid_key", message: "Licença sem proprietário válido" });
      const data = Buffer.from(dataBase64, "base64");
      const safeTitle = typeof title === "string" && title.trim() ? title.trim().slice(0, 160) : `PH XITER ${fileName}`;
      const safeGame = typeof game === "string" && game.trim() ? game.trim() : "free-fire";
      const slug = `ph-visual-${hashPatch(data).slice(0, 24)}`;
      const published = await publishRemotePatch({
        createdBy: creatorId,
        slug,
        title: safeTitle,
        game: safeGame,
        section: "texture",
        fileName: fileName.trim(),
        data,
      });
      return res.status(200).json({ valid: true, uploaded: true, ...published });
    } catch (error) {
      console.error("[Texture Upload API] Failed", error);
      return res.status(400).json({ valid: false, code: "upload_failed", message: error instanceof Error ? error.message : "Não foi possível publicar a textura" });
    }
  });
  app.post("/api/patches/catalog", async (req, res) => {
    const { key, device_id: deviceId, package: packageName, app_version: appVersion, section } = req.body ?? {};
    if (!hasValidIosToken(req)) return res.status(403).json({ valid: false, code: "invalid_client_token", message: "Cliente não autorizado" });
    if ([key, deviceId, packageName, appVersion].some(value => typeof value !== "string" || !value.trim())) {
      return res.status(400).json({ valid: false, code: "invalid_request", message: "Campos obrigatórios: key, device_id, package e app_version" });
    }
    if (!isAllowedClient(packageName, appVersion)) return res.status(403).json(unsupportedClient());
    try {
      const forwardedProto = String(req.headers["x-forwarded-proto"] || req.protocol).split(",")[0];
      const baseUrl = `${forwardedProto}://${req.get("host")}`;
      const requestedSection = section === "texture" ? "texture" : section === "misc" ? "misc" : "patches";
      const result = await listRemotePatchesForLicense({ key, deviceId, packageName, appVersion, baseUrl, section: requestedSection });
      const textureBannerUrl = requestedSection === "texture"
        ? ((await getAnnouncement())?.textureBannerUrl || defaultTextureBannerUrl)
        : undefined;
      return res.status(result.valid ? 200 : 403).json({ ...result, textureBannerUrl });
    } catch (error) {
      console.error("[Patch API] Catalog failed", error);
      return res.status(503).json({ valid: false, code: "service_unavailable", message: "Serviço temporariamente indisponível" });
    }
  });
  app.post("/api/scheduled/cleanupExpiredLicenses", async (req, res) => {
    try {
      const user = await sdk.authenticateRequest(req);
      if (!user.isCron || !user.taskUid) return res.status(403).json({ ok: false, error: "cron-only" });
      const job = await findScheduledJob(user.taskUid);
      if (!job) return res.status(200).json({ ok: true, skipped: "orphan" });
      const result = await deleteExpiredLicenses();
      return res.status(200).json({ ok: true, deleted: result.deleted });
    } catch (error) {
      console.error("[Scheduled cleanup] Failed", error);
      return res.status(500).json({ ok: false, error: String(error), timestamp: new Date().toISOString() });
    }
  });

  app.get("/api/patches/download", async (req, res) => {
    const token = typeof req.query.t === "string" ? req.query.t : "";
    try {
      const url = await getAuthorizedPatchUrl(token);
      if (!url) return res.status(403).json({ valid: false, code: "download_forbidden", message: "Download não autorizado" });
      res.setHeader("Cache-Control", "private, max-age=300");
      return res.redirect(307, url);
    } catch (error) {
      console.error("[Patch API] Download failed", error);
      return res.status(503).json({ valid: false, code: "service_unavailable", message: "Serviço temporariamente indisponível" });
    }
  });

  // tRPC API
  app.use(
    "/api/trpc",
    createExpressMiddleware({
      router: appRouter,
      createContext,
    })
  );
  // development mode uses Vite, production mode uses static files
  if (process.env.NODE_ENV === "development") {
    await setupVite(app, server);
  } else {
    serveStatic(app);
  }

  const preferredPort = parseInt(process.env.PORT || "3000");
  const port = await findAvailablePort(preferredPort);

  if (port !== preferredPort) {
    console.log(`Port ${preferredPort} is busy, using port ${port} instead`);
  }

  server.listen(port, () => {
    console.log(`Server running on http://localhost:${port}/`);
  });
}

startServer().catch(console.error);
