// Faseela e-mail templates (bilingual AR/EN). Pure functions: no I/O, no secrets. Imported by index.ts.
const APP_URL = (Deno.env.get("APP_URL") ?? "https://gen-lang-client-0319369264.web.app").replace(/\/$/, "");

export function escapeHtml(value: unknown): string {
  return String(value ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c] as string));
}

function money(minor: unknown, currency: unknown): string {
  const amount = Number(minor);
  if (!Number.isFinite(amount)) return "";
  return `${(amount / 100).toFixed(2)} ${escapeHtml(currency || "USD")}`;
}

function when(ms: unknown): string {
  const n = Number(ms);
  return Number.isFinite(n) ? new Date(n).toISOString().replace("T", " ").slice(0, 16) + " UTC" : "";
}

function liters(ml: unknown): string {
  const n = Number(ml);
  return Number.isFinite(n) ? `${(n / 1000).toFixed(2).replace(/\.?0+$/, "")} L` : "";
}

/** Amount with its unit: 'kg' = weighed harvest (the value holds grams), otherwise olive oil (the value holds millilitres). */
function quantity(milli: unknown, unit: unknown): string {
  return unit === "kg" ? liters(milli).replace(/ L$/, " kg") : liters(milli);
}

function kindAr(kind: unknown): string {
  return ({ delivery: "تسليم إلى العنوان", pickup: "استلام من المعصرة", donate: "تبرع" } as Record<string, string>)[String(kind)] ?? escapeHtml(kind);
}

function kindEn(kind: unknown): string {
  return ({ delivery: "home delivery", pickup: "pickup at the mill", donate: "donation" } as Record<string, string>)[String(kind)] ?? escapeHtml(kind);
}

function shortId(id: unknown): string {
  return escapeHtml(String(id ?? "").slice(0, 10)).toUpperCase();
}

export type Rendered = { subject: string; ar: string; en: string; cta?: { label_ar: string; label_en: string; href: string } };

type Cta = NonNullable<Rendered["cta"]>;

/**
 * Mails about a weighed harvest (non-olive crops): the database sends unit 'kg' and the amount in grams.
 * Returns null for every other template, so render() continues with the common texts.
 */
function renderHarvest(template: string, p: Record<string, unknown>, tree: string, note: string, dash: Cta): Rendered | null {
  const qty = quantity(p.litersMl, "kg");
  const id = shortId(p.requestId);
  // A harvest row has no mill behind it, so "pickup" names no place here.
  const kAr = ({ delivery: "تسليم إلى العنوان", pickup: "استلام", donate: "تبرع" } as Record<string, string>)[String(p.kind)] ?? escapeHtml(p.kind);
  const kEn = ({ delivery: "home delivery", pickup: "pickup", donate: "donation" } as Record<string, string>)[String(p.kind)] ?? escapeHtml(p.kind);
  switch (template) {
    case "oil_allocated":
      return {
        subject: "حصتك من المحصول جاهزة · Your harvest share has been allocated",
        ar: `اعتُمد المحصول الموزون للشجرة ${tree} (موسم ${escapeHtml(p.seasonYear)}، شهادة ${escapeHtml(p.certificateSerial)}). نصيبك: <strong>${qty}</strong>. يمكنك الآن طلب التسليم أو الاستلام أو التبرع من لوحة التحكم.`,
        en: `The weighed harvest of tree ${tree} was certified (season ${escapeHtml(p.seasonYear)}, certificate ${escapeHtml(p.certificateSerial)}). Your share: <strong>${qty}</strong>. You can now request delivery, pickup or a donation from your dashboard.`,
        cta: dash,
      };
    case "oil_request_received":
      return {
        subject: "استلمنا طلب المحصول · We received your harvest request",
        ar: `استلمنا طلبك ${id}: ${kAr} · ${qty} من المحصول الموزون. سيراجعه فريق المالية وتصلك رسالة عند كل خطوة.`,
        en: `We received your request ${id}: ${kEn} · ${qty} of weighed harvest. Finance will review it and you get an e-mail at every step.`,
        cta: dash,
      };
    case "oil_request_approved":
      return {
        subject: "تم اعتماد طلب المحصول · Your harvest request was approved",
        ar: `اعتُمد طلبك ${id} (${kAr} · ${qty} من المحصول الموزون) وهو الآن قيد التنفيذ.${note}`,
        en: `Your request ${id} (${kEn} · ${qty} of weighed harvest) was approved and is being fulfilled.${note}`,
        cta: dash,
      };
    case "oil_request_fulfilled":
      return {
        subject: "تم تنفيذ طلب المحصول · Your harvest request is complete",
        ar: `نُفّذ طلبك ${id} (${kAr} · ${qty} من المحصول الموزون).${note}`,
        en: `Your request ${id} (${kEn} · ${qty} of weighed harvest) has been fulfilled.${note}`,
        cta: dash,
      };
    case "oil_request_rejected":
      return {
        subject: "طلب المحصول · Your harvest request",
        ar: `لم نتمكن من تنفيذ طلبك ${id} (${qty} من المحصول الموزون). أُعيدت الكمية إلى رصيدك ويمكنك إرسال طلب جديد.${note}`,
        en: `We could not fulfil your request ${id} (${qty} of weighed harvest). The amount is back in your balance and you can send a new request.${note}`,
        cta: dash,
      };
    // Sent to whoever recorded the harvest (mill_id 'farm'); the serial is the weighing record, not a lab certificate.
    case "batch_certified":
      return {
        subject: "اعتُمد المحصول الموزون · Weighed harvest approved",
        ar: `اعتُمد المحصول الموزون للشجرة ${tree}. رقم سجل الحصاد (محضر الوزن): <strong>${escapeHtml(p.certificateSerial)}</strong>.${note}`,
        en: `The weighed harvest of tree ${tree} was approved. Harvest record (weighing record): <strong>${escapeHtml(p.certificateSerial)}</strong>.${note}`,
      };
    case "batch_rejected":
      return {
        subject: "المحصول الموزون لم يُعتمد · Weighed harvest not approved",
        ar: `لم يُعتمد المحصول الموزون للشجرة ${tree}.${note}`,
        en: `The weighed harvest of tree ${tree} was not approved.${note}`,
      };
    default:
      return null;
  }
}

export function render(template: string, p: Record<string, unknown>): Rendered {
  const tree = escapeHtml(p.treeId);
  const amount = money(p.amountMinor, p.currency);
  const note = p.note ? `<br><em>${escapeHtml(p.note)}</em>` : "";
  const dash = { label_ar: "فتح لوحة التحكم", label_en: "Open dashboard", href: `${APP_URL}/` };
  if (p.unit === "kg") {
    const harvest = renderHarvest(template, p, tree, note, dash);
    if (harvest) return harvest;
  }
  switch (template) {
    case "reservation_created":
      return {
        subject: "حجزك قيد الانتظار · Your reservation is waiting for payment",
        ar: `تم حجز ${escapeHtml(p.shareCount)} حصة في الشجرة ${tree}${p.includesLand ? " مع قطعة الأرض" : ""}. المبلغ: <strong>${amount}</strong>. يرجى رفع إشعار التحويل قبل <strong>${when(p.expiresAt)}</strong>، وإلا يُلغى الحجز تلقائياً. رقم الطلب: ${shortId(p.requestId)}.`,
        en: `You reserved ${escapeHtml(p.shareCount)} share(s) of tree ${tree}${p.includesLand ? " including the land parcel" : ""}. Amount: <strong>${amount}</strong>. Upload your transfer receipt before <strong>${when(p.expiresAt)}</strong>, otherwise the reservation is released automatically. Request ${shortId(p.requestId)}.`,
        cta: dash,
      };
    case "proof_received":
      return {
        subject: "استلمنا إشعار الدفع · We received your payment receipt",
        ar: `استلمنا إشعار الدفع لطلبك ${shortId(p.requestId)} (الشجرة ${tree}، ${amount}). سيراجعه فريق المالية خلال 72 ساعة؛ ستصلك رسالة بالنتيجة.`,
        en: `We received the payment receipt for request ${shortId(p.requestId)} (tree ${tree}, ${amount}). Finance reviews it within 72 hours; you will get the result by e-mail.`,
        cta: dash,
      };
    case "payment_approved":
      return {
        subject: "تم اعتماد حصتك · Your share is confirmed",
        ar: `تم اعتماد الدفع واعتمدت حصتك: ${escapeHtml(p.shareCount)} حصة في الشجرة ${tree} (${amount}). تظهر الآن في محفظتك.${note}`,
        en: `Your payment was approved and your share is confirmed: ${escapeHtml(p.shareCount)} share(s) of tree ${tree} (${amount}). It now appears in your portfolio.${note}`,
        cta: dash,
      };
    case "payment_rejected":
      return {
        subject: "لم نتمكن من اعتماد الدفع · We could not confirm your payment",
        ar: `لم نتمكن من اعتماد إشعار الدفع لطلبك ${shortId(p.requestId)} (الشجرة ${tree}، ${amount}). أُلغي الحجز.${note}<br>يمكنك إنشاء طلب جديد ورفع إشعار واضح.`,
        en: `We could not confirm the payment receipt for request ${shortId(p.requestId)} (tree ${tree}, ${amount}). The reservation was released.${note}<br>You can create a new request and upload a clear receipt.`,
        cta: dash,
      };
    case "reservation_expired":
      return {
        subject: "انتهت مهلة الحجز · Your reservation expired",
        ar: `انتهت مهلة الدفع لطلبك ${shortId(p.requestId)} (الشجرة ${tree}، ${amount}) وأُعيدت الحصص إلى السوق. يمكنك الحجز مجدداً في أي وقت.`,
        en: `The payment window for request ${shortId(p.requestId)} (tree ${tree}, ${amount}) has closed and the shares are back on the marketplace. You can reserve again at any time.`,
        cta: dash,
      };
    case "review_needed":
      return {
        subject: `مراجعة مطلوبة · Review needed: ${escapeHtml(p.queue)}`,
        ar: `يوجد عنصر جديد بانتظار المراجعة في قائمة <strong>${escapeHtml(p.queue)}</strong>${p.amountMinor ? ` (${amount})` : ""}${tree ? ` · الشجرة ${tree}` : ""}.`,
        en: `A new item is waiting in the <strong>${escapeHtml(p.queue)}</strong> queue${p.amountMinor ? ` (${amount})` : ""}${tree ? ` · tree ${tree}` : ""}.`,
        cta: { label_ar: "فتح مكتب الموافقات", label_en: "Open approvals desk", href: `${APP_URL}/` },
      };
    case "review_overdue":
      return {
        subject: "مراجعات متأخرة · Overdue payment reviews",
        ar: `${escapeHtml(p.count)} طلب(ات) دفع تجاوزت مهلة المراجعة (72 ساعة). يرجى المعالجة اليوم.`,
        en: `${escapeHtml(p.count)} payment request(s) exceeded the 72-hour review SLA. Please process them today.`,
        cta: dash,
      };
    case "role_approved":
      return {
        subject: "تم اعتماد طلب الدور · Your role application was approved",
        ar: `تم اعتماد طلبك للدور <strong>${escapeHtml(p.requestedRole)}</strong>. سجّل الدخول للوصول إلى بوابتك.${note}`,
        en: `Your application for the role <strong>${escapeHtml(p.requestedRole)}</strong> was approved. Sign in to access your portal.${note}`,
        cta: dash,
      };
    case "role_rejected":
      return {
        subject: "طلب الدور · Your role application",
        ar: `لم يُعتمد طلبك للدور <strong>${escapeHtml(p.requestedRole)}</strong> في الوقت الحالي.${note}`,
        en: `Your application for the role <strong>${escapeHtml(p.requestedRole)}</strong> was not approved at this time.${note}`,
      };
    case "farmer_update_published":
      return {
        subject: "نُشر تقريرك الميداني · Your field report was published",
        ar: `نُشر تقريرك (${escapeHtml(p.eventType)}) للشجرة ${tree} للمستثمرين.${note}`,
        en: `Your field report (${escapeHtml(p.eventType)}) for tree ${tree} is now visible to investors.${note}`,
      };
    case "farmer_update_rejected":
      return {
        subject: "تقريرك الميداني يحتاج إلى تعديل · Your field report needs changes",
        ar: `لم يُنشر تقريرك (${escapeHtml(p.eventType)}) للشجرة ${tree}.${note}`,
        en: `Your field report (${escapeHtml(p.eventType)}) for tree ${tree} was not published.${note}`,
      };
    case "batch_certified":
      return {
        subject: "اعتُمدت دفعة العصر · Pressing batch certified",
        ar: `اعتُمدت دفعة العصر للشجرة ${tree}. رقم الشهادة: <strong>${escapeHtml(p.certificateSerial)}</strong>.${note}`,
        en: `The pressing batch for tree ${tree} was certified. Certificate: <strong>${escapeHtml(p.certificateSerial)}</strong>.${note}`,
      };
    case "batch_rejected":
      return {
        subject: "دفعة العصر لم تُعتمد · Pressing batch not certified",
        ar: `لم تُعتمد دفعة العصر للشجرة ${tree}.${note}`,
        en: `The pressing batch for tree ${tree} was not certified.${note}`,
      };
    case "onboarding_one":
      return {
        subject: "كيف تعمل فسيلة · How Faseela works",
        ar: `أهلاً بك في فسيلة. كل شجرة زيتون مقسّمة إلى 4 حصص؛ تحجز حصتك، تحوّل المبلغ، ترفع إشعار التحويل، ويعتمده فريق المالية خلال 72 ساعة. بعدها تتابع شجرتك من الحقل إلى المعصرة مع تقارير مصوّرة وشهادات عصر معتمدة.`,
        en: `Welcome to Faseela. Every olive tree is split into 4 shares: reserve yours, transfer the amount, upload the receipt, and Finance confirms it within 72 hours. From then on you follow your tree from the grove to the mill with photo reports and certified pressing batches.`,
        cta: { label_ar: "تصفّح الأشجار", label_en: "Browse trees", href: `${APP_URL}/#marketplace` },
      };
    case "onboarding_three":
      return {
        subject: "ماذا يحدث بعد الحجز · What happens after you reserve",
        ar: `الحجز يحتفظ بالحصة لمدة 48 ساعة حتى ترفع إشعار التحويل، ثم تبقى قيد المراجعة حتى يعتمدها فريق المالية. كل خطوة تصلك برسالة. لا رسوم خفية، والسعر الذي تراه في السوق هو السعر النهائي.`,
        en: `A reservation holds the share for 48 hours until you upload the transfer receipt; it then stays under review until Finance confirms it. You get an e-mail at every step. No hidden fees — the marketplace price is the final price.`,
        cta: { label_ar: "تصفّح الأشجار", label_en: "Browse trees", href: `${APP_URL}/#marketplace` },
      };
    case "onboarding_seven":
      return {
        subject: "هل لديك سؤال؟ · Any questions before your first tree?",
        ar: `مرّ أسبوع على انضمامك ولم تحجز شجرتك الأولى بعد. إن كان لديك سؤال عن الدفع أو الأرض أو تقارير الحقل، أجب على هذه الرسالة وسنرد عليك شخصياً.`,
        en: `It has been a week since you joined and you have not reserved your first tree yet. If you have a question about payment, land parcels or field reports, reply to this e-mail and a person will answer.`,
        cta: dash,
      };
    case "oil_allocated":
      return {
        subject: "زيتك جاهز · Your olive oil has been allocated",
        ar: `اعتُمدت دفعة العصر للشجرة ${tree} (موسم ${escapeHtml(p.seasonYear)}، شهادة ${escapeHtml(p.certificateSerial)}). نصيبك: <strong>${liters(p.litersMl)}</strong>. يمكنك الآن طلب التسليم أو الاستلام من المعصرة أو التبرع من لوحة التحكم.`,
        en: `The pressing batch for tree ${tree} was certified (season ${escapeHtml(p.seasonYear)}, certificate ${escapeHtml(p.certificateSerial)}). Your share: <strong>${liters(p.litersMl)}</strong>. You can now request delivery, pickup at the mill or a donation from your dashboard.`,
        cta: dash,
      };
    case "oil_request_received":
      return {
        subject: "استلمنا طلب الزيت · We received your oil request",
        ar: `استلمنا طلبك ${shortId(p.requestId)}: ${kindAr(p.kind)} · ${liters(p.litersMl)}. سيراجعه فريق المالية وتصلك رسالة عند كل خطوة.`,
        en: `We received your request ${shortId(p.requestId)}: ${kindEn(p.kind)} · ${liters(p.litersMl)}. Finance will review it and you get an e-mail at every step.`,
        cta: dash,
      };
    case "oil_request_approved":
      return {
        subject: "تم اعتماد طلب الزيت · Your oil request was approved",
        ar: `اعتُمد طلبك ${shortId(p.requestId)} (${kindAr(p.kind)} · ${liters(p.litersMl)}) وهو الآن قيد التنفيذ.${note}`,
        en: `Your request ${shortId(p.requestId)} (${kindEn(p.kind)} · ${liters(p.litersMl)}) was approved and is being fulfilled.${note}`,
        cta: dash,
      };
    case "oil_request_fulfilled":
      return {
        subject: "تم تنفيذ طلب الزيت · Your oil request is complete",
        ar: `نُفّذ طلبك ${shortId(p.requestId)} (${kindAr(p.kind)} · ${liters(p.litersMl)}). بالصحة والعافية.${note}`,
        en: `Your request ${shortId(p.requestId)} (${kindEn(p.kind)} · ${liters(p.litersMl)}) has been fulfilled. Enjoy.${note}`,
        cta: dash,
      };
    case "oil_request_rejected":
      return {
        subject: "طلب الزيت · Your oil request",
        ar: `لم نتمكن من تنفيذ طلبك ${shortId(p.requestId)} (${liters(p.litersMl)}). أُعيد الزيت إلى رصيدك ويمكنك إرسال طلب جديد.${note}`,
        en: `We could not fulfil your request ${shortId(p.requestId)} (${liters(p.litersMl)}). The oil is back in your balance and you can send a new request.${note}`,
        cta: dash,
      };
    case "gift_created": {
      // The code is shown once here and in the dashboard response; the database stores only its hash.
      const code = escapeHtml(p.code);
      const to = p.recipientName ? ` لـ ${escapeHtml(p.recipientName)}` : "";
      const toEn = p.recipientName ? ` for ${escapeHtml(p.recipientName)}` : "";
      return {
        subject: "رمز الهدية الخاص بك · Your Faseela gift code",
        ar: `أنشأت هدية${to}: ${escapeHtml(p.shareCount)} حصة من الشجرة ${tree}. رمز الهدية: <strong style="font-size:20px;letter-spacing:2px;">${code}</strong><br>شاركه مع المُهدى إليه؛ يُستعمل مرة واحدة فقط وينتهي في ${when(p.expiresAt)}. احتفظ بالرمز سرًا — من يملكه يستطيع استلام الهدية.`,
        en: `You created a gift${toEn}: ${escapeHtml(p.shareCount)} share(s) of tree ${tree}. Gift code: <strong style="font-size:20px;letter-spacing:2px;">${code}</strong><br>Share it with the recipient; it can be redeemed once and expires on ${when(p.expiresAt)}. Keep the code private — whoever holds it can claim the gift.`,
        cta: { label_ar: "صفحة الهدية", label_en: "Gift page", href: `${APP_URL}/?gift=${encodeURIComponent(String(p.code ?? ""))}` },
      };
    }
    case "gift_redeemed":
      return {
        subject: "تم استلام هديتك · Your gift was redeemed",
        ar: `${p.recipientName ? escapeHtml(p.recipientName) : "المُهدى إليه"} استلم هديتك: ${escapeHtml(p.shareCount)} حصة من الشجرة ${tree}. انتقلت الحصة الآن إلى حسابه وسيتابع الشجرة من لوحته.`,
        en: `${p.recipientName ? escapeHtml(p.recipientName) : "The recipient"} redeemed your gift: ${escapeHtml(p.shareCount)} share(s) of tree ${tree}. The share now lives in their account and they follow the tree from their dashboard.`,
        cta: dash,
      };
    case "gift_received":
      return {
        subject: "وصلتك هدية زيتون · An olive tree gift is yours",
        ar: `أصبحت رعاية ${escapeHtml(p.shareCount)} حصة من الشجرة ${tree} باسمك.${p.message ? `<br><em>«${escapeHtml(p.message)}»</em>` : ""}<br>تابع الشجرة وتقارير الحقل ونصيبك من الزيت من لوحة التحكم.`,
        en: `Stewardship of ${escapeHtml(p.shareCount)} share(s) of tree ${tree} is now yours.${p.message ? `<br><em>“${escapeHtml(p.message)}”</em>` : ""}<br>Follow the tree, its field reports and your oil allocation from the dashboard.`,
        cta: dash,
      };
    case "referral_rewarded":
      return {
        subject: "رصيد زيت إضافي · Referral reward: extra olive oil",
        ar: p.role === "referrer"
          ? `شكرًا لتوصيتك! اكتمل أول شراء لصديقك، وأُضيف <strong>${liters(p.litersMl)}</strong> من الزيت إلى رصيدك. يُضاف تلقائيًا إلى طلب الزيت التالي.`
          : `أهلاً بك! لأنك انضممت عبر توصية، أُضيف <strong>${liters(p.litersMl)}</strong> من الزيت إلى رصيدك. يُضاف تلقائيًا إلى طلب الزيت التالي.`,
        en: p.role === "referrer"
          ? `Thank you for the recommendation! Your friend's first purchase is complete and <strong>${liters(p.litersMl)}</strong> of olive oil was added to your balance. It is merged into your next oil request automatically.`
          : `Welcome! Because you joined through a recommendation, <strong>${liters(p.litersMl)}</strong> of olive oil was added to your balance. It is merged into your next oil request automatically.`,
        cta: dash,
      };
    case "payment_change_pending":
      return {
        subject: "تغيير حسابات الدفع بانتظار الموافقة · Payment account change awaits approval",
        ar: `اقترح أحد المشرفين تغيير حسابات استلام الدفعات (${escapeHtml(p.channels)} قناة). لا يسري التغيير إلا بعد موافقة مشرف آخر من لوحة الإدارة. إن لم تكن على علم بهذا الطلب، ارفضه وراجع سجل التدقيق فوراً.`,
        en: `An admin proposed a change to the receiving accounts (${escapeHtml(p.channels)} channel(s)). It only takes effect after a different admin approves it in the admin panel. If you do not recognise this request, reject it and check the audit log immediately.`,
        cta: dash,
      };
    case "payment_accounts_changed":
      return {
        subject: "تنبيه أمني: تغيّرت حسابات استلام الدفعات · Security notice: receiving accounts changed",
        ar: `تم تغيير حسابات استلام الدفعات المعروضة للمستثمرين (${escapeHtml(p.channels)} قناة)${p.fourEyes ? " بموافقة مشرف ثانٍ" : " من قبل مشرف واحد"}. إن لم يكن هذا التغيير متوقعاً، افتح لوحة الإدارة فوراً، صحّح الحسابات وأوقف الحساب المعني.`,
        en: `The receiving accounts shown to investors were changed (${escapeHtml(p.channels)} channel(s))${p.fourEyes ? " with a second admin's approval" : " by a single admin"}. If this change is unexpected, open the admin panel now, correct the accounts and suspend the account involved.`,
        cta: dash,
      };
    case "ops_alert":
      return {
        subject: "تنبيه تشغيلي · Faseela ops alert",
        ar: `رسائل فاشلة خلال 24 ساعة: ${escapeHtml(p.failedEmails)} · أخطاء العميل خلال ساعة: ${escapeHtml(p.clientErrorsLastHour)}. افتح حالة النظام في لوحة الإدارة.`,
        en: `Failed e-mails in 24 h: ${escapeHtml(p.failedEmails)} · client errors in the last hour: ${escapeHtml(p.clientErrorsLastHour)}. Open the system status in the admin panel.`,
        cta: dash,
      };
    case "admin_digest":
      // Weekly figures from private.run_housekeeping (rule weekly_digest). "owners" = accounts with an active share.
      return {
        subject: "ملخص الأسبوع · Faseela weekly summary",
        ar: `الحسابات: ${escapeHtml(p.users)} (+${escapeHtml(p.newUsers)} خلال 7 أيام) · الكفلاء أصحاب حصص فعّالة: ${escapeHtml(p.owners)} · دفعات معتمدة خلال 7 أيام: <strong>${money(p.approvedMinor, p.currency)}</strong> · دفعات بانتظار المراجعة: ${escapeHtml(p.openReviews)} · رسائل فاشلة خلال 7 أيام: ${escapeHtml(p.failedMails)}.`,
        en: `Accounts: ${escapeHtml(p.users)} (+${escapeHtml(p.newUsers)} in the last 7 days) · sponsors with an active share: ${escapeHtml(p.owners)} · payments approved in the last 7 days: <strong>${money(p.approvedMinor, p.currency)}</strong> · payments waiting for review: ${escapeHtml(p.openReviews)} · failed e-mails in the last 7 days: ${escapeHtml(p.failedMails)}.`,
        cta: dash,
      };
    case "order_placed":
      return {
        subject: "طلبك بانتظار الدفع · Your order is waiting for payment",
        ar: `استلمنا طلبك ${shortId(p.orderId)}. المبلغ الإجمالي: <strong>${amount}</strong>. يرجى التحويل مع ذكر المرجع <strong>${escapeHtml(p.paymentReference)}</strong> قبل <strong>${when(p.expiresAt)}</strong>، ثم أكّد التحويل في التطبيق. بيانات الحساب المصرفي تجدها في التطبيق.`,
        en: `We received your order ${shortId(p.orderId)}. Total: <strong>${amount}</strong>. Please transfer it with the reference <strong>${escapeHtml(p.paymentReference)}</strong> before <strong>${when(p.expiresAt)}</strong>, then confirm the transfer in the app. You find the bank details in the app.`,
        cta: dash,
      };
    case "order_paid":
      return {
        subject: "تم تأكيد الدفع · Your payment was confirmed",
        ar: `تم تأكيد دفعتك (${amount}) للطلب ${shortId(p.orderId)}. نجهّز الشحنة الآن.`,
        en: `Your payment (${amount}) for order ${shortId(p.orderId)} was confirmed. We are preparing the shipment.`,
        cta: dash,
      };
    case "order_rejected":
      return {
        subject: "تعذّر تأكيد الدفع · Your payment could not be confirmed",
        ar: `تعذّر تأكيد الدفع للطلب ${shortId(p.orderId)} (${amount}) وأُلغي الطلب.${p.note ? ` السبب: ${escapeHtml(p.note)}` : ""}`,
        en: `The payment for order ${shortId(p.orderId)} (${amount}) could not be confirmed and the order was cancelled.${p.note ? ` Reason: ${escapeHtml(p.note)}` : ""}`,
        cta: dash,
      };
    case "order_shipped":
      return {
        subject: "طلبك في الطريق · Your order is on its way",
        ar: `تم شحن طلبك ${shortId(p.orderId)}.${p.trackingCode ? ` رقم التتبع: <strong>${escapeHtml(p.trackingCode)}</strong>` : ""}`,
        en: `Your order ${shortId(p.orderId)} was shipped.${p.trackingCode ? ` Tracking code: <strong>${escapeHtml(p.trackingCode)}</strong>` : ""}`,
        cta: dash,
      };
    case "order_expired":
      return {
        subject: "انتهت مهلة الطلب · Your order expired",
        ar: `انتهت مهلة الدفع للطلب ${shortId(p.orderId)} (${amount}) وأُلغي تلقائياً. يمكنك الطلب مجدداً في أي وقت.`,
        en: `The payment window for order ${shortId(p.orderId)} (${amount}) has closed and the order was released. You can order again at any time.`,
        cta: dash,
      };
    case "farm_order_paid":
      return {
        subject: "طلب جديد لمزرعتك · A new paid order for your farm",
        ar: `وصل طلب مدفوع ${shortId(p.orderId)} لمزرعتك. رصيدك من هذا الطلب بعد رسم الخدمة: <strong>${amount}</strong>. التفاصيل في التطبيق.`,
        en: `A paid order ${shortId(p.orderId)} arrived for your farm. Your credit from it after the service fee: <strong>${amount}</strong>. See the app for the items.`,
        cta: dash,
      };
    case "order_refunded":
      return {
        subject: "تم إلغاء طلبك وسيُعاد المبلغ · Your order was cancelled and will be refunded",
        ar: `أُلغي طلبك المدفوع ${shortId(p.orderId)} وسنعيد إليك المبلغ (${amount}) بتحويل مصرفي.${p.note ? ` السبب: ${escapeHtml(p.note)}` : ""}`,
        en: `Your paid order ${shortId(p.orderId)} was cancelled. We return the amount (${amount}) to you by bank transfer.${p.note ? ` Reason: ${escapeHtml(p.note)}` : ""}`,
        cta: dash,
      };
    case "farm_payout":
      return {
        subject: "تم تحويل رصيد لمزرعتك · A payout to your farm was made",
        ar: `حوّلنا إلى مزرعتك مبلغ <strong>${amount}</strong>. مرجع التحويل: ${escapeHtml(p.reference)}.`,
        en: `We transferred <strong>${amount}</strong> to your farm. Transfer reference: ${escapeHtml(p.reference)}.`,
        cta: dash,
      };
    // Harvest pre-orders (20261204000100_harvest_presale.sql). funded/failed go to the farm and to the buyers alike.
    case "harvest_offer_listed":
      return {
        subject: "عرض الحصاد منشور · Your harvest pre-order is live",
        ar: `وافق مراجعان على عرض الحصاد «${escapeHtml(p.name)}» وأصبح متاحاً للطلب المسبق حتى ${escapeHtml(p.saleUntil)}.`,
        en: `Two reviewers approved your harvest pre-order "${escapeHtml(p.name)}". Customers can order it until ${escapeHtml(p.saleUntil)}.`,
        cta: dash,
      };
    case "harvest_offer_rejected":
      return {
        subject: "عرض الحصاد يحتاج تعديلاً · Your harvest pre-order needs changes",
        ar: `لم يُنشر عرض الحصاد «${escapeHtml(p.name)}» بعد.${note} عدّل العرض في التطبيق وأرسله للمراجعة من جديد.`,
        en: `Your harvest pre-order "${escapeHtml(p.name)}" was not published yet.${note} Edit it in the app and send it for review again.`,
        cta: dash,
      };
    case "harvest_offer_funded":
      return {
        subject: "اكتمل الحد الأدنى للطلب المسبق · The harvest pre-order is confirmed",
        ar: `بلغ الطلب المسبق «${escapeHtml(p.name)}» حدّه الأدنى (${escapeHtml(p.soldUnits)} من ${escapeHtml(p.minUnits)} وحدة). التسليم مخطط بين ${escapeHtml(p.deliveryFrom)} و${escapeHtml(p.deliveryUntil)}.`,
        en: `The harvest pre-order "${escapeHtml(p.name)}" reached its minimum (${escapeHtml(p.soldUnits)} of ${escapeHtml(p.minUnits)} units). Delivery is planned between ${escapeHtml(p.deliveryFrom)} and ${escapeHtml(p.deliveryUntil)}.`,
        cta: dash,
      };
    case "harvest_offer_failed":
      return {
        subject: "لم يكتمل الطلب المسبق · The harvest pre-order did not go ahead",
        ar: `لم يبلغ الطلب المسبق «${escapeHtml(p.name)}» حدّه الأدنى (${escapeHtml(p.soldUnits)} من ${escapeHtml(p.minUnits)} وحدة)، فلن يُسلَّم. تُعاد المبالغ المدفوعة كاملة بتحويل مصرفي.`,
        en: `The harvest pre-order "${escapeHtml(p.name)}" did not reach its minimum (${escapeHtml(p.soldUnits)} of ${escapeHtml(p.minUnits)} units) and will not be delivered. Every payment is refunded in full by bank transfer.`,
        cta: dash,
      };
    case "harvest_offer_delivered":
      return {
        subject: "اكتملت تسوية الطلب المسبق · Harvest pre-order settled",
        ar: `تم تسليم كل طلبات الحصاد المسبق، وأصبح رصيدها المتبقي (الإجمالي ${amount}) قابلاً للتحويل إلى مزرعتك.`,
        en: `Every order of the harvest pre-order was delivered. Its remaining credit (total ${amount}) can now be paid out to your farm.`,
        cta: dash,
      };
    default:
      throw new Error(`unknown template ${template}`);
  }
}

