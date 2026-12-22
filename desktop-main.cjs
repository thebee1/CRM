const { app, BrowserWindow, dialog, shell } = require("electron");
const fs = require("node:fs");
const http = require("node:http");
const path = require("node:path");

const HOST = "127.0.0.1";
const PORT = 3000;
const ORIGIN = `http://${HOST}:${PORT}`;
const FILES = new Map([
  ["/", ["index.html", "text/html; charset=utf-8"]],
  ["/index.html", ["index.html", "text/html; charset=utf-8"]],
  ["/supabase-config.js", ["supabase-config.js", "text/javascript; charset=utf-8"]],
  ["/logo.jpeg", ["logo.jpeg", "image/jpeg"]],
]);

let server;
let mainWindow;

function isLocalUrl(url) {
  try {
    return new URL(url).origin === ORIGIN;
  } catch {
    return false;
  }
}

function openExternalUrl(url) {
  try {
    const protocol = new URL(url).protocol;
    if (["http:", "https:", "mailto:", "tel:"].includes(protocol)) {
      void shell.openExternal(url);
    }
  } catch {
    return;
  }
}

function createLocalServer() {
  return http.createServer((request, response) => {
    if (request.method !== "GET" && request.method !== "HEAD") {
      response.writeHead(405, { Allow: "GET, HEAD" }).end();
      return;
    }

    let pathname;
    try {
      pathname = new URL(request.url ?? "/", ORIGIN).pathname;
    } catch {
      response.writeHead(400).end();
      return;
    }

    const file = FILES.get(pathname);
    if (!file) {
      response.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" }).end("Not found");
      return;
    }

    fs.readFile(path.join(__dirname, file[0]), (error, content) => {
      if (error) {
        console.error("Unable to read desktop app asset:", error.message);
        response.writeHead(500, { "Content-Type": "text/plain; charset=utf-8" }).end("App asset unavailable");
        return;
      }
      response.writeHead(200, {
        "Content-Type": file[1],
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
      });
      response.end(request.method === "HEAD" ? undefined : content);
    });
  });
}

async function startLocalServer() {
  server = createLocalServer();
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(PORT, HOST, () => {
      server.removeListener("error", reject);
      resolve();
    });
  });
}

async function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1440,
    height: 920,
    minWidth: 900,
    minHeight: 640,
    show: false,
    autoHideMenuBar: true,
    backgroundColor: "#f1f1f1",
    webPreferences: {
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });

  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    openExternalUrl(url);
    return { action: "deny" };
  });
  mainWindow.webContents.on("will-navigate", (event, url) => {
    if (!isLocalUrl(url)) {
      event.preventDefault();
      openExternalUrl(url);
    }
  });
  mainWindow.once("ready-to-show", () => mainWindow.show());
  await mainWindow.loadURL(`${ORIGIN}/`);
}

app.whenReady().then(async () => {
  try {
    await startLocalServer();
    await createWindow();
  } catch (error) {
    console.error("Unable to start Nexus ERP desktop app:", error);
    const message = error.code === "EADDRINUSE"
      ? "Le port local 3000 est déjà utilisé. Fermez l’application ou le service qui l’occupe, puis réessayez."
      : error.message;
    dialog.showErrorBox("Démarrage impossible", message);
    app.quit();
  }
});

app.on("window-all-closed", () => {
  if (server) {
    server.close();
    server = null;
  }
  app.quit();
});
