// The player styles' drawings. Each is drawn once per size (and cover) and kept as a picture; nothing is drawn per
// frame. All are safe off the main thread.
#import <UIKit/UIKit.h>

// The cover printed in two inks on paper: `light` as a screen of dots over the mid tones, `dark` over the shadows, with a
// ragged edge. `cover` fills `size`.
UIImage *SGRTexturePrint(UIImage *cover, CGSize size, CGFloat scale, UIColor *paper, UIColor *light, UIColor *dark);
// A band of dots growing toward the bottom edge, on nothing.
UIImage *SGRTextureDots(CGSize size, CGFloat scale, UIColor *color);
// The cover on a round screen of `dots` lamps across, each as bright as the cover is there.
UIImage *SGRTextureLamps(UIImage *cover, CGFloat side, CGFloat scale, NSInteger dots);
// A black record without its label: grooves, the gaps between songs, a sheen that stays while the label turns.
UIImage *SGRTextureRecord(CGFloat side, CGFloat scale);
// The cover cut round.
UIImage *SGRTextureDisc(UIImage *cover, CGFloat side, CGFloat scale);
// A white tonearm from the top right of `size` to a head at the bottom left.
UIImage *SGRTextureArm(CGSize size, CGFloat scale);
// A cross head screw.
UIImage *SGRTextureScrew(CGFloat side, CGFloat scale);
// The cover under water: its reds gone.
UIImage *SGRTextureSunk(UIImage *cover, CGSize size, CGFloat scale);
// The web of light on the surface, white on nothing; it repeats across and down.
UIImage *SGRTextureCaustics(CGFloat side);
// Slanted beams of light, white on nothing.
UIImage *SGRTextureRays(CGSize size);
// Small specks adrift, on nothing; it repeats down.
UIImage *SGRTextureSpecks(CGSize size, CGFloat scale);
// The cover's own color as a flat ground light enough for black text.
UIColor *SGRTextureGround(UIImage *cover);
