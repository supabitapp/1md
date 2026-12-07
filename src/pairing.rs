use super::{Command, State};
use gpui_kit::{prelude::*, *};
use onemd_notebook::network::Network;
use qrcodegen::{QrCode, QrCodeEcc};
use std::sync::Arc;

pub(super) enum InviteAction {
    Show,
    Copy,
}

pub(super) struct InvitationQr {
    code: String,
    matrix: Arc<QrCode>,
}

impl InvitationQr {
    pub(super) fn image(&self) -> impl IntoElement {
        let matrix = self.matrix.clone();
        canvas(
            |_, _, _| (),
            move |bounds, _, window, _| {
                window.paint_quad(fill(bounds, rgb(0xffffff)));
                let n = matrix.size();
                let scale = window.scale_factor();
                let side = f32::from(bounds.size.width);
                let unit = (side * scale / (n + 8) as f32).floor() / scale;
                let margin = (side - unit * n as f32) / 2.0;
                for y in 0..n {
                    let mut x = 0;
                    while x < n {
                        let start = x;
                        while x < n && matrix.get_module(x, y) {
                            x += 1;
                        }
                        if start < x {
                            let origin = bounds.origin
                                + point(
                                    px(margin + start as f32 * unit),
                                    px(margin + y as f32 * unit),
                                );
                            window.paint_quad(fill(
                                Bounds::new(origin, size(px((x - start) as f32 * unit), px(unit))),
                                rgb(0x000000),
                            ));
                        }
                        x += 1;
                    }
                }
            },
        )
        .size(px(252.))
        .flex_shrink_0()
    }
}

impl State {
    pub(super) fn request_invitation(&mut self, action: InviteAction, c: &mut Context<Self>) {
        self.invite_action = Some(action);
        self.command(Command::Invite);
        c.notify();
    }

    pub(super) fn invitation_ready(&mut self, code: String, c: &mut Context<Self>) {
        let Some(active) = self
            .network
            .as_ref()
            .and_then(Network::active_invitation)
            .filter(|i| i.code == code)
        else {
            return;
        };
        match self.invite_action.take() {
            Some(InviteAction::Show) => match QrCode::encode_text(&active.url(), QrCodeEcc::Medium)
            {
                Ok(matrix) => {
                    self.invitation_qr = Some(InvitationQr {
                        code,
                        matrix: Arc::new(matrix),
                    })
                }
                Err(_) => {
                    self.status =
                        "This invitation is too large for a QR code. Use Copy invitation.".into()
                }
            },
            Some(InviteAction::Copy) => {
                c.write_to_clipboard(ClipboardItem::new_string(code.clone()));
                let remaining = active
                    .expires_at
                    .saturating_duration_since(std::time::Instant::now());
                c.spawn(async move |_, c| {
                    c.background_executor().timer(remaining).await;
                    c.update(|c| {
                        if c.read_from_clipboard().and_then(|i| i.text()).as_deref() == Some(&code)
                        {
                            c.write_to_clipboard(ClipboardItem::new_string(String::new()));
                        }
                    });
                })
                .detach();
                self.status = "Invitation copied".into();
            }
            None => {}
        }
    }

    pub(super) fn hide_inactive_qr(&mut self, c: &mut Context<Self>) {
        if self.invitation_qr.as_ref().is_some_and(|qr| {
            self.network
                .as_ref()
                .and_then(Network::active_invitation)
                .is_none_or(|i| i.code != qr.code)
        }) {
            self.invitation_qr = None;
            c.notify();
        }
    }
}
