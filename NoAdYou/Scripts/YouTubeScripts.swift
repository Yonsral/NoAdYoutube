import Foundation

enum YouTubeScripts {
    static func buildUserScript(
        adBlockEnabled: Bool,
        backgroundPlayEnabled: Bool,
        autoSkipAds: Bool
    ) -> String {
        let adBlockFlag = adBlockEnabled ? "true" : "false"
        let bgPlayFlag = backgroundPlayEnabled ? "true" : "false"
        let autoSkipFlag = autoSkipAds ? "true" : "false"

        return #"""
        (function() {
            'use strict';
            if (window.__noAdYouInjected) return;
            window.__noAdYouInjected = true;

            const CONFIG = {
                adBlock: \#(adBlockFlag),
                backgroundPlay: \#(bgPlayFlag),
                autoSkip: \#(autoSkipFlag)
            };

            function postToNative(payload) {
                try {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.noAdYouBridge) {
                        window.webkit.messageHandlers.noAdYouBridge.postMessage(payload);
                    }
                } catch (_) {}
            }

            // 1. Background Playback Bypass (prevent YouTube from pausing on screen lock / app switch)
            if (CONFIG.backgroundPlay) {
                try {
                    Object.defineProperty(document, 'hidden', {
                        configurable: true,
                        get: function() { return false; }
                    });
                    Object.defineProperty(document, 'webkitHidden', {
                        configurable: true,
                        get: function() { return false; }
                    });
                    Object.defineProperty(document, 'visibilityState', {
                        configurable: true,
                        get: function() { return 'visible'; }
                    });
                    Object.defineProperty(document, 'webkitVisibilityState', {
                        configurable: true,
                        get: function() { return 'visible'; }
                    });
                } catch (_) {}

                const blockedEvents = new Set(['visibilitychange', 'webkitvisibilitychange', 'pagehide', 'freeze']);
                const origDocAdd = Document.prototype.addEventListener;
                Document.prototype.addEventListener = function(type, listener, options) {
                    if (blockedEvents.has(type)) return;
                    return origDocAdd.call(this, type, listener, options);
                };
                const origWinAdd = Window.prototype.addEventListener;
                Window.prototype.addEventListener = function(type, listener, options) {
                    if (blockedEvents.has(type)) return;
                    return origWinAdd.call(this, type, listener, options);
                };
                window.addEventListener('visibilitychange', function(e) {
                    e.stopImmediatePropagation();
                }, true);
            }

            // 2. Strip Ad Payloads from JSON & Network Requests
            function stripAdsFromObject(obj) {
                if (!obj || typeof obj !== 'object') return obj;
                const adKeys = [
                    'adPlacements',
                    'playerAds',
                    'adSlots',
                    'adBreakHeartbeatParams',
                    'ad3Module'
                ];
                let removed = false;
                for (const key of adKeys) {
                    if (key in obj) {
                        delete obj[key];
                        removed = true;
                    }
                }
                if (removed) {
                    postToNative({ type: 'adBlocked' });
                }
                if (obj.playerResponse && typeof obj.playerResponse === 'object') {
                    stripAdsFromObject(obj.playerResponse);
                }
                return obj;
            }

            if (CONFIG.adBlock) {
                // Hook JSON.parse
                const origParse = JSON.parse;
                JSON.parse = function(text, reviver) {
                    const result = origParse.call(this, text, reviver);
                    return stripAdsFromObject(result);
                };

                // Hook window.fetch
                const adUrlPattern = /\/(pagead|ptracking|api\/stats\/ads|youtubei\/v1\/player\/ad_break)|doubleclick\.net|googlesyndication\.com|googleadservices\.com/i;
                const origFetch = window.fetch;
                window.fetch = async function(input, init) {
                    const url = typeof input === 'string' ? input : (input && input.url) || '';
                    if (adUrlPattern.test(url)) {
                        postToNative({ type: 'adBlocked' });
                        return new Response('{}', {
                            status: 200,
                            headers: { 'Content-Type': 'application/json' }
                        });
                    }
                    const response = await origFetch.apply(this, arguments);
                    if (/\/youtubei\/v1\/(player|next|browse)/i.test(url)) {
                        try {
                            const cloned = response.clone();
                            const text = await cloned.text();
                            const parsed = origParse(text);
                            stripAdsFromObject(parsed);
                            return new Response(JSON.stringify(parsed), {
                                status: response.status,
                                statusText: response.statusText,
                                headers: response.headers
                            });
                        } catch (_) {
                            return response;
                        }
                    }
                    return response;
                };

                // Hook XMLHttpRequest
                const origXhrOpen = XMLHttpRequest.prototype.open;
                XMLHttpRequest.prototype.open = function(method, url) {
                    this.__noAdYouBlocked = typeof url === 'string' && adUrlPattern.test(url);
                    return origXhrOpen.apply(this, arguments);
                };
                const origXhrSend = XMLHttpRequest.prototype.send;
                XMLHttpRequest.prototype.send = function() {
                    if (this.__noAdYouBlocked) {
                        postToNative({ type: 'adBlocked' });
                        return;
                    }
                    return origXhrSend.apply(this, arguments);
                };

                // Inject CSS to hide ad banners & promo overlays
                const injectAdCSS = function() {
                    if (document.getElementById('noadyou-style')) return;
                    const style = document.createElement('style');
                    style.id = 'noadyou-style';
                    style.textContent = `
                        ytm-promoted-sparkles-web-renderer,
                        ytm-promoted-video-renderer,
                        ytm-companion-slot-renderer,
                        ytm-statement-banner-renderer,
                        ytm-brand-video-singleton-renderer,
                        ytm-mealbar-promo-renderer,
                        ytd-ad-slot-renderer,
                        ytd-promoted-sparkles-web-renderer,
                        #player-ads,
                        .ytp-ad-module,
                        .ytp-ad-overlay-container,
                        .ytp-ad-player-overlay,
                        .ytp-ad-image-overlay,
                        .ytp-ad-action-interstitial,
                        .ad-created,
                        a[href*="googleadservices.com"],
                        a[href*="doubleclick.net"] {
                            display: none !important;
                            visibility: hidden !important;
                            height: 0 !important;
                            opacity: 0 !important;
                            pointer-events: none !important;
                        }
                    `;
                    (document.head || document.documentElement).appendChild(style);
                };

                if (document.head || document.documentElement) {
                    injectAdCSS();
                } else {
                    document.addEventListener('DOMContentLoaded', injectAdCSS, { once: true });
                }

                // Auto-skip / fast-forward fallback if any video ad slips through
                if (CONFIG.autoSkip) {
                    let mutedByUs = false;
                    const checkAndSkipAds = function() {
                        const player = document.querySelector('#movie_player, .html5-video-player');
                        const video = document.querySelector('video');
                        const isAd = player && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting'));

                        if (isAd && video) {
                            if (!video.muted) {
                                video.muted = true;
                                mutedByUs = true;
                            }
                            try {
                                video.playbackRate = 16;
                                if (Number.isFinite(video.duration) && video.duration > 0.5 && video.currentTime < video.duration - 0.2) {
                                    video.currentTime = video.duration - 0.1;
                                }
                            } catch (_) {}

                            const skipSelectors = [
                                '.ytp-ad-skip-button',
                                '.ytp-skip-ad-button',
                                '.ytp-ad-skip-button-modern',
                                'button.ytp-ad-skip-button-modern',
                                '.ytp-ad-overlay-close-button'
                            ];
                            for (const sel of skipSelectors) {
                                const btn = document.querySelector(sel);
                                if (btn) {
                                    btn.click();
                                    postToNative({ type: 'adBlocked' });
                                }
                            }
                        } else if (video && mutedByUs) {
                            video.muted = false;
                            video.playbackRate = 1;
                            mutedByUs = false;
                        }
                    };

                    setInterval(checkAndSkipAds, 350);
                }
            }

            // 3. Video ID & Title Detector for Offline Downloader
            let lastVideoId = '';
            let lastTitle = '';

            function extractVideoId(href) {
                try {
                    const u = new URL(href);
                    if (u.searchParams.has('v')) {
                        return u.searchParams.get('v') || '';
                    }
                    const shortsMatch = u.pathname.match(/\/shorts\/([a-zA-Z0-9_-]{11})/);
                    if (shortsMatch) return shortsMatch[1];
                    const liveMatch = u.pathname.match(/\/live\/([a-zA-Z0-9_-]{11})/);
                    if (liveMatch) return liveMatch[1];
                } catch (_) {}
                return '';
            }

            function extractTitle() {
                const el = document.querySelector('h2.slim-video-information-title, .slim-video-information-title, h1.ytd-watch-metadata');
                if (el && el.textContent && el.textContent.trim().length > 0) {
                    return el.textContent.trim();
                }
                return (document.title || '').replace(/\s*-\s*YouTube$/i, '').trim();
            }

            function reportVideoState() {
                const videoId = extractVideoId(window.location.href);
                const title = extractTitle();
                if (videoId !== lastVideoId || (videoId && title !== lastTitle)) {
                    lastVideoId = videoId;
                    lastTitle = title;
                    postToNative({
                        type: 'videoChanged',
                        videoId: videoId,
                        title: title,
                        url: window.location.href
                    });
                }
            }

            const origPushState = history.pushState;
            history.pushState = function() {
                const ret = origPushState.apply(this, arguments);
                setTimeout(reportVideoState, 150);
                return ret;
            };
            const origReplaceState = history.replaceState;
            history.replaceState = function() {
                const ret = origReplaceState.apply(this, arguments);
                setTimeout(reportVideoState, 150);
                return ret;
            };
            window.addEventListener('popstate', function() { setTimeout(reportVideoState, 150); });
            window.addEventListener('yt-navigate-finish', function() { setTimeout(reportVideoState, 150); });
            setInterval(reportVideoState, 1000);
            reportVideoState();
        })();
        """#
    }
}
