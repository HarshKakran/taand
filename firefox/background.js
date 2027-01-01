// Tells the Taand app which page is open, only while its focus timer runs, and
// opens the page Taand names. Nothing goes anywhere else.
let taand = null;
let watching = false;

async function report() {
  if (!watching) return;
  const [tab] = await browser.tabs.query({ active: true, lastFocusedWindow: true });
  if (tab && tab.url) taand?.postMessage({ tab: tab.id, url: tab.url, isPrivate: tab.incognito });
}

function connect() {
  taand = browser.runtime.connectNative("local.taand.app");
  taand.onMessage.addListener(order => {
    if (order.watch !== undefined) { watching = order.watch; report(); }
    if (order.url) browser.tabs.update(order.tab, { url: order.url }).catch(() => {});
  });
  taand.onDisconnect.addListener(() => {
    taand = null;
    watching = false;
    setTimeout(connect, 60000);   // Taand may not be set up yet, or has moved
  });
}

browser.tabs.onActivated.addListener(report);
browser.tabs.onUpdated.addListener(report, { properties: ["url", "status"] });
browser.windows.onFocusChanged.addListener(report);
connect();
