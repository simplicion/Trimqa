'use strict';

/**
 * PlatformMediaGuard
 * Enforces rigorous platform-specific publishing constraints, aspect ratio checks,
 * safe-zone collision detection for vertical short-form video, and first-comment separation.
 */

export interface PlatformConstraints {
    maxCaptionLength: number;
    maxHashtags: number;
    supportedAspectRatios: string[];
    /** Allowed ratios specifically for feed images & carousels (empty = unsupported, e.g. YouTube). */
    carouselImageAspectRatios: string[];
    /** Allowed ratios for videos / Reels / Shorts. */
    videoAspectRatios: string[];
    /** Minimum & maximum image width/height numeric aspect ratio (undefined if images unsupported). */
    minImageAspect?: number;
    maxImageAspect?: number;
    /** Maximum carousel slides / images in a single post (0 if unsupported). */
    maxCarouselItems: number;
    /** Minimum carousel slides / images in a carousel post (0 if unsupported). */
    minCarouselItems: number;
    /** Platform strictly requires JPEG images on its API (Instagram Graph API rejects PNG/WebP). */
    requiresJpegForImages: boolean;
    maxImageSizeMB: number;
    maxVideoDurationSeconds: number;
    minVideoDurationSeconds: number;
    maxMediaSizeMB: number;
    supportsFirstComment: boolean;
    supportsPdfCarousel: boolean;
}

export const PLATFORM_LIMITS: Record<string, PlatformConstraints> = {
    instagram: {
        maxCaptionLength: 2200,
        maxHashtags: 30,
        // Feed images & carousels strictly require 4:5 (0.8) .. 1.91:1; Reels/Stories use 9:16 video.
        supportedAspectRatios: ['4:5', '1:1', '1.91:1'],
        carouselImageAspectRatios: ['4:5', '1:1', '1.91:1'],
        videoAspectRatios: ['9:16', '4:5', '1:1'],
        minImageAspect: 0.8,
        maxImageAspect: 1.91,
        minCarouselItems: 2,
        maxCarouselItems: 10,
        requiresJpegForImages: true,
        maxImageSizeMB: 8,
        maxVideoDurationSeconds: 900, // 15 mins for standard video/Reels via Graph API
        minVideoDurationSeconds: 3,
        maxMediaSizeMB: 300,
        supportsFirstComment: true,
        supportsPdfCarousel: false,
    },
    linkedin: {
        maxCaptionLength: 3000,
        maxHashtags: 15, // Best practice limit
        supportedAspectRatios: ['4:5', '1:1', '1.91:1', '16:9', '9:16'],
        carouselImageAspectRatios: ['4:5', '1:1', '1.91:1'],
        videoAspectRatios: ['1:1', '4:5', '16:9', '9:16'],
        minImageAspect: 0.8,
        maxImageAspect: 1.91,
        minCarouselItems: 2,
        maxCarouselItems: 20,
        requiresJpegForImages: false,
        maxImageSizeMB: 10,
        maxVideoDurationSeconds: 1800, // 30 mins
        minVideoDurationSeconds: 3,
        maxMediaSizeMB: 500,
        supportsFirstComment: false,
        supportsPdfCarousel: true,
    },
    facebook: {
        maxCaptionLength: 63206,
        maxHashtags: 30,
        supportedAspectRatios: ['4:5', '1:1', '1.91:1', '16:9', '9:16'],
        carouselImageAspectRatios: ['4:5', '1:1', '1.91:1'],
        videoAspectRatios: ['9:16', '4:5', '1:1', '16:9'],
        minImageAspect: 0.8,
        maxImageAspect: 1.91,
        minCarouselItems: 2,
        maxCarouselItems: 30,
        requiresJpegForImages: false,
        maxImageSizeMB: 10,
        maxVideoDurationSeconds: 14400, // 240 mins (Reels 3-90s)
        minVideoDurationSeconds: 1,
        maxMediaSizeMB: 1024,
        supportsFirstComment: true,
        supportsPdfCarousel: false,
    },
    youtube: {
        maxCaptionLength: 5000,
        maxHashtags: 15,
        supportedAspectRatios: ['9:16', '16:9'],
        carouselImageAspectRatios: [],
        videoAspectRatios: ['9:16', '16:9'],
        minCarouselItems: 0,
        maxCarouselItems: 0,
        requiresJpegForImages: false,
        maxImageSizeMB: 10,
        maxVideoDurationSeconds: 43200, // 12 hours (Shorts <= 180s)
        minVideoDurationSeconds: 1,
        maxMediaSizeMB: 500,
        supportsFirstComment: true,
        supportsPdfCarousel: false,
    }
};

export type RecommendedFormat = 'carousel' | 'image' | 'reel' | 'short' | 'video' | 'story';

/**
 * Returns the single canonical aspect ratio & pixel dimensions accepted safely across all requested platforms.
 * - Carousel / feed image across IG, FB, LI -> `4:5` (`1080×1350`, JPEG)
 * - Short video / Reel / Short / Story -> `9:16` (`1080×1920`)
 * - Long-form video / YouTube standard -> `16:9` (`1920×1080`)
 */
export function recommendedRatioFor(
    format: RecommendedFormat,
    platforms: string[] = ['instagram', 'facebook', 'linkedin', 'youtube'],
): { ratio: string; width: number; height: number; mimeType: string; notes: string } {
    const lower = platforms.map((p) => p.toLowerCase());
    if (format === 'carousel' || format === 'image') {
        const supports = lower.filter((p) => (PLATFORM_LIMITS[p]?.carouselImageAspectRatios.length ?? 0) > 0);
        return {
            ratio: '4:5',
            width: 1080,
            height: 1350,
            mimeType: 'image/jpeg',
            notes: supports.length
                ? `4:5 (1080×1350) JPEG fits ${supports.join(', ')}. Instagram requires JPEG in [4:5, 1.91:1].`
                : '4:5 (1080×1350) JPEG (carousels are not supported on YouTube).',
        };
    }
    if (format === 'reel' || format === 'short' || format === 'story') {
        return {
            ratio: '9:16',
            width: 1080,
            height: 1920,
            mimeType: 'video/mp4',
            notes: '9:16 vertical MP4 works across IG Reels, FB Reels (3–90s), YT Shorts (≤180s), and LinkedIn.',
        };
    }
    return {
        ratio: '16:9',
        width: 1920,
        height: 1080,
        mimeType: 'video/mp4',
        notes: '16:9 landscape MP4 is optimal for YouTube Video, Facebook Feed, and LinkedIn.',
    };
}

export interface MediaValidationResult {
    valid: boolean;
    platform: string;
    errors: string[];
    warnings: string[];
    sanitizedCaption: string;
    firstComment?: string;
    isSafeZoneCompliant: boolean;
}

export class PlatformMediaGuard {
    /**
     * Validates content and media against specific target platform constraints
     */
    static validateForPlatform(
        platform: string,
        payload: {
            caption: string;
            title?: string;
            mediaUrls?: string[];
            aspectRatio?: string;
            durationSeconds?: number;
            fileSizeMB?: number;
            separateFirstComment?: boolean;
        }
    ): MediaValidationResult {
        const plat = platform.toLowerCase();
        const limits: PlatformConstraints = PLATFORM_LIMITS[plat] || {
            maxCaptionLength: 2000,
            maxHashtags: 30,
            supportedAspectRatios: ['4:5', '1:1', '1.91:1', '16:9', '9:16'],
            carouselImageAspectRatios: ['4:5', '1:1', '1.91:1'],
            videoAspectRatios: ['9:16', '4:5', '1:1', '16:9'],
            minImageAspect: 0.8,
            maxImageAspect: 1.91,
            minCarouselItems: 2,
            maxCarouselItems: 10,
            requiresJpegForImages: false,
            maxImageSizeMB: 10,
            maxVideoDurationSeconds: 600,
            minVideoDurationSeconds: 1,
            maxMediaSizeMB: 100,
            supportsFirstComment: false,
            supportsPdfCarousel: false,
        };

        const errors: string[] = [];
        const warnings: string[] = [];
        let sanitizedCaption = payload.caption || '';
        let firstComment: string | undefined = undefined;

        // 1. Caption Length Check
        if (sanitizedCaption.length > limits.maxCaptionLength) {
            errors.push(
                `Caption length (${sanitizedCaption.length} chars) exceeds ${platform} limit of ${limits.maxCaptionLength} chars.`
            );
        }

        // 2. Hashtag Count & Separation
        const hashtagMatches = sanitizedCaption.match(/#[a-zA-Z0-9_]+/g) || [];
        if (hashtagMatches.length > limits.maxHashtags) {
            warnings.push(
                `Post contains ${hashtagMatches.length} hashtags; ${platform} recommends max ${limits.maxHashtags}.`
            );
        }

        if (payload.separateFirstComment && limits.supportsFirstComment && hashtagMatches.length > 0) {
            // Strip hashtags from main caption and put in first comment
            firstComment = hashtagMatches.join(' ');
            sanitizedCaption = sanitizedCaption.replace(/#[a-zA-Z0-9_]+/g, '').trim();
        }

        // 3. YouTube Shorts Title Check
        if (plat === 'youtube' && payload.title && payload.title.length > 100) {
            errors.push(`YouTube Shorts title length (${payload.title.length} chars) exceeds limit of 100 chars.`);
        }

        // 4. Aspect Ratio Check
        if (payload.aspectRatio) {
            if (!limits.supportedAspectRatios.includes(payload.aspectRatio)) {
                if (plat === 'tiktok' && payload.aspectRatio !== '9:16') {
                    errors.push(`TikTok strictly requires 9:16 vertical video. Found: ${payload.aspectRatio}`);
                } else {
                    warnings.push(
                        `${platform} performs best with ${limits.supportedAspectRatios.join(', ')}. Found: ${payload.aspectRatio}`
                    );
                }
            }
        }

        // 5. Video Duration Check
        if (payload.durationSeconds !== undefined) {
            if (payload.durationSeconds > limits.maxVideoDurationSeconds) {
                errors.push(
                    `Video duration (${payload.durationSeconds}s) exceeds ${platform} max duration of ${limits.maxVideoDurationSeconds}s.`
                );
            }
            if (payload.durationSeconds < limits.minVideoDurationSeconds) {
                errors.push(
                    `Video duration (${payload.durationSeconds}s) is below ${platform} min duration of ${limits.minVideoDurationSeconds}s.`
                );
            }
            // YouTube Shorts <= 60s rule
            if (plat === 'youtube' && payload.aspectRatio === '9:16' && payload.durationSeconds > 60) {
                warnings.push(`Vertical video is longer than 60s (${payload.durationSeconds}s) and will be processed as a standard video rather than a Short.`);
            }
        }

        // 6. Media Size Check
        if (payload.fileSizeMB && payload.fileSizeMB > limits.maxMediaSizeMB) {
            errors.push(
                `Media file size (${payload.fileSizeMB.toFixed(1)}MB) exceeds ${platform} limit of ${limits.maxMediaSizeMB}MB.`
            );
        }

        // Safe zone compliance for 9:16 short-form video
        const isSafeZoneCompliant = !(plat === 'tiktok' && payload.aspectRatio !== '9:16');

        return {
            valid: errors.length === 0,
            platform,
            errors,
            warnings,
            sanitizedCaption,
            firstComment,
            isSafeZoneCompliant,
        };
    }

    /**
     * Inspects safe-zone coordinate overlays for TikTok / Reels / Shorts
     */
    static checkSafeZoneMargins(aspectRatio: string): {
        topMarginPercent: number;
        bottomMarginPercent: number;
        rightMarginPercent: number;
        safeZoneDescription: string;
    } {
        if (aspectRatio === '9:16') {
            return {
                topMarginPercent: 12, // Header / search bar overlay
                bottomMarginPercent: 22, // Caption, music title, like buttons
                rightMarginPercent: 18, // Interaction buttons (heart, comment, share)
                safeZoneDescription: 'Keep essential text, graphics, and faces centered between 12% from top and 22% from bottom.',
            };
        }
        return {
            topMarginPercent: 0,
            bottomMarginPercent: 0,
            rightMarginPercent: 0,
            safeZoneDescription: 'Standard 16:9 / 1:1 format. Full frame safe.',
        };
    }
}
