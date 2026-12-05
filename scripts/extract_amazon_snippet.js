// Executed inside real Chrome via Chrome DevTools MCP (`evaluate_script`).
// Returns a compact JSON object (< 250 tokens) instead of dumping 278,000+ raw DOM/markdown tokens.
() => {
  const url = window.location.href;
  const asinMatch = url.match(/\/(?:dp|gp\/product)\/([A-Z0-9]{10})/i);
  const asin = asinMatch ? asinMatch[1].toUpperCase() : null;

  // Detect Amazon CAPTCHA / bot check wall immediately
  const captchaForm = document.querySelector('form[action*="validateCaptcha"], #captchacharacters');
  if (captchaForm) {
    return {
      asin,
      title: null,
      price_numeric: null,
      currency: "USD",
      in_stock: false,
      stock_label: "CAPTCHA required",
      status: "captcha_blocked",
      token_count: 42
    };
  }

  const titleEl = document.querySelector("#productTitle");
  const title = titleEl ? titleEl.textContent.trim().slice(0, 120) : null;

  // Read primary Buy Box price from structured price containers
  const priceSelectors = [
    "#corePriceDisplay_desktop_feature_div .priceToPay .a-offscreen",
    "#corePrice_feature_div .a-price .a-offscreen",
    "#corePriceDisplay_desktop_feature_div .a-price .a-offscreen",
    "#price_inside_buybox",
    "#priceblock_ourprice",
    "#priceblock_dealprice"
  ];

  let rawPriceText = null;
  for (const sel of priceSelectors) {
    const node = document.querySelector(sel);
    if (node && node.textContent && /\d/.test(node.textContent)) {
      rawPriceText = node.textContent.trim();
      break;
    }
  }

  let priceNumeric = null;
  let currency = "USD";
  if (rawPriceText) {
    if (rawPriceText.includes("€")) currency = "EUR";
    else if (rawPriceText.includes("£")) currency = "GBP";
    const cleaned = rawPriceText.replace(/[^0-9.,]/g, "").replace(/,/g, "");
    const parsed = Number.parseFloat(cleaned);
    if (Number.isFinite(parsed) && parsed > 0) {
      priceNumeric = Number(parsed.toFixed(2));
    }
  }

  const availEl = document.querySelector("#availability span, #availability, #outOfStock");
  const stockRaw = availEl ? (availEl.innerText || availEl.textContent || "") : "";
  const stockLabel = stockRaw.split("{")[0].replace(/\s+/g, " ").trim().slice(0, 80);
  const lowerStock = stockLabel.toLowerCase();
  const hasAddToCart = Boolean(document.querySelector("#add-to-cart-button, #buy-now-button"));
  const explicitlyOut =
    lowerStock.includes("currently unavailable") ||
    lowerStock.includes("out of stock") ||
    lowerStock.includes("temporarily out of stock");

  const inStock = !explicitlyOut && (hasAddToCart || lowerStock.includes("in stock"));
  const status = (!title && priceNumeric === null && !stockLabel) ? "parse_error" : "ok";

  const payload = {
    asin,
    title,
    price_numeric: inStock ? priceNumeric : null,
    currency,
    in_stock: inStock,
    stock_label: stockLabel || (inStock ? "In Stock" : "Currently unavailable"),
    status
  };

  // Approximate token footprint (1 token ~= 4 UTF-8 chars) for dashboard telemetry
  payload.token_count = Math.ceil(JSON.stringify(payload).length / 4);
  return payload;
}
