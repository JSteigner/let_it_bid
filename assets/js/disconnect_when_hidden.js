// Closes the LiveView socket once the tab has been hidden for `afterMs`, and
// reconnects as soon as it's shown again (LiveView remounts the page with
// fresh state). The app runs on a host that stops idle machines, and an open
// socket counts as activity, so without this a forgotten background tab would
// keep the machine, and the demo bidders, running for as long as it's open.
export default function disconnectWhenHidden(liveSocket, {afterMs}) {
  let timer = null

  const onVisibilityChange = () => {
    if (document.hidden) {
      timer ??= setTimeout(() => liveSocket.disconnect(), afterMs)
    } else {
      clearTimeout(timer)
      timer = null
      if (!liveSocket.isConnected()) liveSocket.connect()
    }
  }

  document.addEventListener("visibilitychange", onVisibilityChange)
  // A tab opened in the background starts hidden.
  onVisibilityChange()
}
