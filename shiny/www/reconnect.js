(function () {
  let disconnected = false;
  let timer = null;
  let request = null;

  function stopPolling() {
    disconnected = false;
    window.clearInterval(timer);
    timer = null;
    if (request) request.abort();
  }

  async function checkServer() {
    if (!disconnected || request || navigator.onLine === false) return;

    const controller = new AbortController();
    request = controller;
    const timeout = window.setTimeout(function () { controller.abort(); }, 4000);
    try {
      // Use the app URL, including any reverse-proxy path prefix.
      const response = await window.fetch(window.location.href, {
        method: "HEAD",
        cache: "no-store",
        credentials: "same-origin",
        signal: controller.signal
      });
      if (response.ok && disconnected && !controller.signal.aborted) {
        stopPolling();
        window.location.reload();
      }
    } catch (_) {
      // Keep the disconnected page visible while the server is unavailable.
    } finally {
      window.clearTimeout(timeout);
      if (request === controller) request = null;
    }
  }

  function initializeReconnect() {
    window.jQuery(document).on("shiny:disconnected", function () {
      if (disconnected) return;
      disconnected = true;
      timer = window.setInterval(checkServer, 5000);
    });
    window.jQuery(document).on("shiny:connected", stopPolling);
    window.addEventListener("online", checkServer);
    document.addEventListener("visibilitychange", function () {
      if (document.visibilityState === "visible") checkServer();
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", initializeReconnect);
  } else {
    initializeReconnect();
  }
})();
