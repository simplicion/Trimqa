import nodemailer from 'nodemailer';

export type OtpPurpose = 'signup' | 'reset_password';

export interface AuthEmailMessage {
    to: string;
    subject: string;
    text: string;
    html: string;
    otp: string;
    purpose: OtpPurpose;
}

export type AuthEmailSender = (msg: AuthEmailMessage) => Promise<void>;

let customSender: AuthEmailSender | null = null;

export function setAuthEmailSender(sender: AuthEmailSender | null): void {
    customSender = sender;
}

function createSmtpTransport() {
    const host = process.env.SMTP_HOST?.trim();
    const user = process.env.SMTP_USER?.trim();
    const pass = process.env.SMTP_PASS?.trim();
    if (!host || !user || !pass) return null;

    const port = Number(process.env.SMTP_PORT || 587) || 587;
    const secure = process.env.SMTP_SECURE === 'true' || port === 465;

    return nodemailer.createTransport({
        host,
        port,
        secure,
        auth: { user, pass },
    });
}

export class EmailDeliveryError extends Error {
    statusCode: number;
    code: string;
    constructor(message: string, code = 'EMAIL_DELIVERY_FAILED', statusCode = 503) {
        super(message);
        this.name = 'EmailDeliveryError';
        this.code = code;
        this.statusCode = statusCode;
    }
}

export async function sendAuthOtpEmail(to: string, otp: string, purpose: OtpPurpose): Promise<void> {
    const isReset = purpose === 'reset_password';
    const subject = isReset
        ? `${otp} is your Trimqa password reset code`
        : `${otp} is your Trimqa email verification code`;
    const heading = isReset ? 'Reset your Trimqa password' : 'Verify your email address';
    const bodyCopy = isReset
        ? 'Use the 6-digit code below to reset your Trimqa account password. This code expires in 10 minutes.'
        : 'Welcome to Trimqa! Enter the 6-digit verification code below to continue creating your account. This code expires in 10 minutes.';

    const text = `${heading}\n\nYour 6-digit code: ${otp}\n\n${bodyCopy}\n\nIf you did not request this, you can safely ignore this email.`;
    const html = `
<!doctype html>
<html>
  <body style="margin:0;padding:24px;background:#09090b;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;color:#fafafa;">
    <div style="max-width:460px;margin:0 auto;background:#121214;border:1px solid #27272a;border-radius:16px;padding:28px;">
      <div style="font-size:20px;font-weight:800;color:#fafafa;margin-bottom:8px;">Trimqa</div>
      <div style="font-size:16px;font-weight:700;color:#fafafa;margin-bottom:10px;">${heading}</div>
      <p style="font-size:14px;line-height:1.5;color:#a1a1aa;margin:0 0 20px 0;">${bodyCopy}</p>
      <div style="background:#18181b;border:1px solid #0066ff;border-radius:12px;padding:16px;text-align:center;margin-bottom:20px;">
        <span style="font-size:32px;font-weight:800;letter-spacing:8px;color:#ffffff;">${otp}</span>
      </div>
      <p style="font-size:12px;line-height:1.5;color:#71717a;margin:0;">If you did not request this code, you can ignore this email.</p>
    </div>
  </body>
</html>`.trim();

    if (customSender) {
        await customSender({ to, subject, text, html, otp, purpose });
        return;
    }

    const transporter = createSmtpTransport();
    if (!transporter) {
        throw new EmailDeliveryError(
            'Email delivery service is not configured on the server.',
            'SMTP_NOT_CONFIGURED',
            503,
        );
    }

    const fromAddress = process.env.EMAIL_FROM?.trim() || process.env.SMTP_USER?.trim() || 'no-reply@180workspace.com';
    try {
        await transporter.sendMail({
            from: `Trimqa <${fromAddress}>`,
            to,
            subject,
            text,
            html,
        });
    } catch (err: any) {
        throw new EmailDeliveryError(
            `Could not send verification email: ${err?.message || 'SMTP failure'}`,
            'EMAIL_DELIVERY_FAILED',
            502,
        );
    }
}
