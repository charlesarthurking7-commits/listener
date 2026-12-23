// Draws the screens in screens.html as the app would send them from a MacBook Pro's display.
import { chromium } from "playwright";

const folder = new URL(".", import.meta.url);
const browser = await chromium.launch();
const page = await browser.newPage({
    viewport: { width: 1728, height: 1116 },
    deviceScaleFactor: 2383 / 1728,
});
await page.goto(new URL("screens.html", folder).href);
for (const id of await page.locator(".screen").evaluateAll((screens) => screens.map((screen) => screen.id))) {
    await page.goto(new URL(`screens.html#${id}`, folder).href);
    await page.screenshot({ path: new URL(`${id}.jpg`, folder).pathname, type: "jpeg", quality: 95 });
}
await browser.close();
