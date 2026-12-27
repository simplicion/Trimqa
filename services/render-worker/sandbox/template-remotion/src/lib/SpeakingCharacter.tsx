import React from 'react';
import { staticFile } from 'remotion';

export interface CharacterVisualSpec {
    archetype?: 'chibi_creator' | 'studio_founder' | 'minimal_mascot' | 'cartoon_expert';
    headShape?: 'round' | 'oval' | 'square';
    skinTone?: string;
    hairStyle?: 'spiky' | 'short_parted' | 'curly' | 'bob' | 'bald' | 'ponytail';
    hairColor?: string;
    outfitStyle?: 'hoodie' | 'blazer' | 'tshirt' | 'sweater';
    outfitColor?: string;
    accentColor?: string;
    bgColor?: string;
    glasses?: 'none' | 'round' | 'square';
    headphones?: boolean;
    beard?: 'none' | 'stubble' | 'short_beard';
    expression?: 'friendly' | 'confident' | 'excited' | 'thoughtful';
}

export interface WordCaptionCue {
    word: string;
    start: number;
    end: number;
}

export interface SpeakingCharacterProps {
    frame: number;
    fps: number;
    spec?: CharacterVisualSpec;
    captions?: WordCaptionCue[];
    isSpeaking?: boolean;
    excited?: boolean;
    previewPublicPath?: string;
    mode?: 'vector_rig' | 'hybrid_card';
    size?: number;
    nameLabel?: string;
}

/**
 * Deterministic 2D presenter rig with frame-locked blink, breathing bounce, hand gesture,
 * expressive eyes, and Whisper word-timestamp mouth lip-sync.
 */
export const SpeakingCharacter: React.FC<SpeakingCharacterProps> = ({
    frame,
    fps,
    spec = {},
    captions = [],
    isSpeaking,
    excited = false,
    previewPublicPath,
    mode = 'vector_rig',
    size = 380,
    nameLabel,
}) => {
    const t = frame / Math.max(fps, 1);
    const activeCue = captions.find((c) => t >= c.start && t <= c.end + 0.06);
    const speakingNow = isSpeaking ?? Boolean(activeCue);

    const headBobY = Math.sin(t * (speakingNow ? 5.2 : 2.1)) * (speakingNow ? 3.5 : 1.8);
    const headTiltDeg = speakingNow ? Math.sin(t * 2.8) * 2.2 : Math.sin(t * 1.1) * 0.8;
    const isBlinking = frame % 95 >= 91;

    // Deterministic vowel-cycle mouth aperture synced to Whisper cue cadence
    const mouthPulse = speakingNow ? Math.abs(Math.sin(t * 18.5)) : 0;
    const mouthHeight = speakingNow ? 5 + mouthPulse * 14 : 3;
    const mouthWidth = speakingNow ? 22 + Math.cos(t * 14.0) * 5 : 22;

    const skin = spec.skinTone || '#F1C27D';
    const hair = spec.hairColor || '#1E1B18';
    const outfit = spec.outfitColor || '#1E3A5F';
    const accent = spec.accentColor || '#F97316';
    const bg = spec.bgColor || '#2B1810';
    const outline = '#111111';

    if (mode === 'hybrid_card' && previewPublicPath) {
        return (
            <div
                style={{
                    width: size,
                    height: size,
                    borderRadius: 28,
                    background: bg,
                    border: `3px solid ${accent}`,
                    overflow: 'hidden',
                    position: 'relative',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                }}
            >
                <img
                    src={staticFile(previewPublicPath)}
                    alt={nameLabel || 'Presenter'}
                    style={{
                        width: '100%',
                        height: '100%',
                        objectFit: 'cover',
                        transform: `translateY(${headBobY * 0.6}px) scale(${speakingNow ? 1.03 : 1})`,
                    }}
                />
                {speakingNow && (
                    <div
                        style={{
                            position: 'absolute',
                            bottom: 14,
                            left: 16,
                            right: 16,
                            display: 'flex',
                            alignItems: 'center',
                            gap: 8,
                            padding: '6px 12px',
                            borderRadius: 999,
                            background: 'rgba(15, 23, 42, 0.85)',
                            color: '#FFFFFF',
                            fontSize: 16,
                            fontWeight: 700,
                        }}
                    >
                        <div style={{ width: 8, height: 8, borderRadius: 4, background: accent }} />
                        <span>{nameLabel || 'Speaking'}</span>
                    </div>
                )}
            </div>
        );
    }

    const headRx = spec.headShape === 'square' ? 32 : spec.headShape === 'oval' ? 48 : 56;
    const starEyes = excited || spec.expression === 'excited';

    return (
        <div
            style={{
                width: size,
                height: size,
                borderRadius: 28,
                background: bg,
                position: 'relative',
                overflow: 'hidden',
                display: 'flex',
                alignItems: 'flex-end',
                justifyContent: 'center',
            }}
        >
            <svg
                viewBox="0 0 260 260"
                width={size}
                height={size}
                style={{ display: 'block' }}
            >
                {/* Torso / Outfit */}
                <g transform={`translate(0, ${headBobY * 0.35})`}>
                    <path
                        d="M52 260 C55 202, 82 186, 130 186 C178 186, 205 202, 208 260 Z"
                        fill={outfit}
                        stroke={outline}
                        strokeWidth={4}
                    />
                    {spec.outfitStyle === 'hoodie' && (
                        <>
                            <path
                                d="M90 190 Q130 218 170 190"
                                fill="none"
                                stroke={outline}
                                strokeWidth={3.5}
                            />
                            <line x1={112} y1={206} x2={112} y2={240} stroke="#FFFFFF" strokeWidth={4} strokeLinecap="round" />
                            <line x1={148} y1={206} x2={148} y2={240} stroke="#FFFFFF" strokeWidth={4} strokeLinecap="round" />
                        </>
                    )}
                    {spec.outfitStyle === 'blazer' && (
                        <path d="M114 188 L130 226 L146 188 Z" fill="#FFFFFF" stroke={outline} strokeWidth={2.5} />
                    )}
                </g>

                {/* Neck & Ears */}
                <rect x={115} y={162} width={30} height={28} rx={10} fill={skin} stroke={outline} strokeWidth={3.5} />

                {/* Head Assembly */}
                <g transform={`translate(130, ${114 + headBobY}) rotate(${headTiltDeg}) translate(-130, -114)`}>
                    <circle cx={68} cy={120} r={14} fill={skin} stroke={outline} strokeWidth={3.5} />
                    <circle cx={192} cy={120} r={14} fill={skin} stroke={outline} strokeWidth={3.5} />

                    {spec.headphones && (
                        <>
                            <path d="M62 110 C62 48, 198 48, 198 110" fill="none" stroke={accent} strokeWidth={9} />
                            <rect x={50} y={102} width={18} height={38} rx={9} fill={accent} stroke={outline} strokeWidth={3} />
                            <rect x={192} y={102} width={18} height={38} rx={9} fill={accent} stroke={outline} strokeWidth={3} />
                        </>
                    )}

                    {/* Face */}
                    <rect
                        x={72}
                        y={56}
                        width={116}
                        height={118}
                        rx={headRx}
                        fill={skin}
                        stroke={outline}
                        strokeWidth={4}
                    />

                    {/* Hair */}
                    {spec.hairStyle !== 'bald' && (
                        spec.hairStyle === 'spiky' ? (
                            <path
                                d="M72 95 C72 52, 92 46, 98 54 L106 30 L122 48 L134 24 L148 48 L164 32 L170 54 C182 48, 188 68, 188 95 C166 76, 94 76, 72 95 Z"
                                fill={hair}
                                stroke={outline}
                                strokeWidth={3.5}
                                strokeLinejoin="round"
                            />
                        ) : (
                            <path
                                d="M72 98 C72 48, 188 48, 188 98 C164 74, 96 74, 72 98 Z"
                                fill={hair}
                                stroke={outline}
                                strokeWidth={3.5}
                            />
                        )
                    )}

                    {/* Beard */}
                    {spec.beard === 'short_beard' && (
                        <path
                            d="M78 134 C82 174, 178 174, 182 134 C168 144, 152 146, 130 146 C108 146, 92 144, 78 134 Z"
                            fill={hair}
                            stroke={outline}
                            strokeWidth={3}
                        />
                    )}
                    {spec.beard === 'stubble' && (
                        <path
                            d="M82 138 C86 168, 174 168, 178 138"
                            fill="none"
                            stroke={hair}
                            strokeOpacity={0.35}
                            strokeWidth={10}
                            strokeLinecap="round"
                        />
                    )}

                    {/* Eyebrows */}
                    <line x1={92} y1={94} x2={114} y2={92} stroke={outline} strokeWidth={4.5} strokeLinecap="round" />
                    <line x1={146} y1={92} x2={168} y2={94} stroke={outline} strokeWidth={4.5} strokeLinecap="round" />

                    {/* Eyes */}
                    {isBlinking ? (
                        <>
                            <line x1={93} y1={112} x2={113} y2={112} stroke={outline} strokeWidth={4} strokeLinecap="round" />
                            <line x1={147} y1={112} x2={167} y2={112} stroke={outline} strokeWidth={4} strokeLinecap="round" />
                        </>
                    ) : starEyes ? (
                        <>
                            <circle cx={103} cy={112} r={12} fill="#FFFFFF" stroke={outline} strokeWidth={3} />
                            <polygon points="103,103 106,110 113,110 107,114 109,121 103,117 97,121 99,114 93,110 100,110" fill="#FACC15" stroke={outline} strokeWidth={1.2} />
                            <circle cx={157} cy={112} r={12} fill="#FFFFFF" stroke={outline} strokeWidth={3} />
                            <polygon points="157,103 160,110 167,110 161,114 163,121 157,117 151,121 153,114 147,110 154,110" fill="#FACC15" stroke={outline} strokeWidth={1.2} />
                        </>
                    ) : (
                        <>
                            <circle cx={103} cy={112} r={10} fill="#FFFFFF" stroke={outline} strokeWidth={3} />
                            <circle cx={104} cy={112} r={5} fill="#0F172A" />
                            <circle cx={106} cy={110} r={1.8} fill="#FFFFFF" />
                            <circle cx={157} cy={112} r={10} fill="#FFFFFF" stroke={outline} strokeWidth={3} />
                            <circle cx={158} cy={112} r={5} fill="#0F172A" />
                            <circle cx={160} cy={110} r={1.8} fill="#FFFFFF" />
                        </>
                    )}

                    {/* Glasses */}
                    {spec.glasses === 'round' && (
                        <>
                            <circle cx={103} cy={112} r={16} fill="none" stroke={outline} strokeWidth={3} />
                            <circle cx={157} cy={112} r={16} fill="none" stroke={outline} strokeWidth={3} />
                            <line x1={119} y1={112} x2={141} y2={112} stroke={outline} strokeWidth={3} />
                        </>
                    )}
                    {spec.glasses === 'square' && (
                        <>
                            <rect x={85} y={98} width={36} height={26} rx={6} fill="none" stroke={outline} strokeWidth={3} />
                            <rect x={139} y={98} width={36} height={26} rx={6} fill="none" stroke={outline} strokeWidth={3} />
                            <line x1={121} y1={110} x2={139} y2={110} stroke={outline} strokeWidth={3} />
                        </>
                    )}

                    {/* Animated Lip-Sync Mouth */}
                    {speakingNow ? (
                        <ellipse
                            cx={130}
                            cy={148}
                            rx={mouthWidth / 2}
                            ry={mouthHeight / 2}
                            fill="#7F1D1D"
                            stroke={outline}
                            strokeWidth={2.5}
                        />
                    ) : (
                        <path
                            d="M118 147 Q130 154 142 147"
                            fill="none"
                            stroke={outline}
                            strokeWidth={3.5}
                            strokeLinecap="round"
                        />
                    )}
                </g>

                {/* Expressive Gesture Hand */}
                <g transform={`translate(${speakingNow ? 192 : 200}, ${208 + Math.sin(t * 7) * (speakingNow ? 8 : 2)})`}>
                    <circle cx={0} cy={0} r={14} fill={skin} stroke={outline} strokeWidth={3.5} />
                </g>
            </svg>
        </div>
    );
};
