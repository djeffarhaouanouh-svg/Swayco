import 'package:flutter/material.dart';

// Re-export the display-translation helper so every importer of this file
// (onboarding, profile) gets `interestLabel(...)` without an extra import.
export 'interests_i18n.dart';

/// The geometric silhouette used for a category's chips ("pins"). Each
/// interest category renders its chips with a distinct shape so the
/// categories are recognisable at a glance (pill vs cut-corner vs leaf …).
enum InterestShape { stadium, rounded, rectangle, leaf, beveled }

/// A predefined "centre d'intérêt" category — a coloured, emoji-led group of
/// selectable tags shown in the profile's "Centres d'intérêt" section and its
/// picker. The [color] tints every chip belonging to the category and [shape]
/// gives the category its own chip silhouette, so the profile keeps a lively,
/// multi-colour, multi-shape tag look while staying on-brand.
class InterestCategory {
  const InterestCategory({
    required this.label,
    required this.emoji,
    required this.color,
    required this.shape,
    required this.options,
  });

  final String label;
  final String emoji;
  final Color color;
  final InterestShape shape;
  final List<String> options;
}

/// A single universal taxonomy shared by every user regardless of
/// nationality — the whole point is that two people who don't speak the same
/// language can both pick "Football" or "Gaming" and have an instant, legible
/// reason to talk to each other. (This replaces the earlier France⇄Japan
/// "what do you love about the other culture" taxonomy, which by design could
/// never produce a shared tag between two French or two Japanese users.)
/// Tags are stored on the profile as their plain label string, so editing
/// these lists later is safe as long as the labels stay stable.
const List<InterestCategory> kInterestCategories = [
  InterestCategory(
    label: 'Musique',
    emoji: '🎵',
    color: Color(0xFFF97316),
    shape: InterestShape.rounded,
    options: [
      'Ariana Grande', 'Taylor Swift', 'Billie Eilish', 'Beyoncé',
      'Rihanna', 'The Weeknd', 'Drake', 'Travis Scott',
      'Bad Bunny', 'Bruno Mars', 'Justin Bieber', 'Dua Lipa',
      'SZA', 'Lana Del Rey', 'Doja Cat', 'Sabrina Carpenter',
      'Olivia Rodrigo', 'Lady Gaga', 'Michael Jackson', 'Adele',
      'Rap', 'R&B', 'Afrobeats', 'Amapiano',
      'K-pop', 'Reggaeton', 'Hip-hop', 'Jazz',
      'Rock', 'EDM', 'House', 'Gospel',
      'Soul', 'Musique latine',
    ],
  ),
  InterestCategory(
    label: 'Célébrités & Pop Culture',
    emoji: '🌟',
    color: Color(0xFFEAB308),
    shape: InterestShape.beveled,
    options: [
      'Ariana Grande', 'Kim Kardashian', 'Kylie Jenner', 'Kendall Jenner',
      'Rihanna', 'Zendaya', 'Bella Hadid', 'Hailey Bieber',
      'Cristiano Ronaldo', 'Lionel Messi', 'Kylian Mbappé', 'LeBron James',
      'MrBeast', 'IShowSpeed', 'Kai Cenat', 'Squeezie',
      'Central Cee', 'Travis Scott', 'Disney', 'Marvel',
      'Netflix', 'Reality TV',
    ],
  ),
  InterestCategory(
    label: 'Sports',
    emoji: '⚽',
    color: Color(0xFF22C55E),
    shape: InterestShape.stadium,
    options: [
      'Football', 'Basketball', 'Tennis', 'Boxe',
      'MMA', 'Formule 1', 'Musculation', 'Course à pied',
      'Natation', 'Cyclisme', 'Volleyball', 'NFL',
      'Rugby', 'Tennis de table', 'Escalade', 'Skateboard',
      'Surf', 'Ski', 'UFC', 'Badminton',
    ],
  ),
  InterestCategory(
    label: 'Lifestyle & personnalité',
    emoji: '✨',
    color: Color(0xFFEF4444),
    shape: InterestShape.leaf,
    options: [
      'Romantique', 'Câlin', 'Chill', 'Fêtard',
      'Noctambule', 'Matinal', 'Yoga', 'Méditation',
      'Self-care', 'Glow up', 'Makeup', 'Skincare',
      'Fashion', 'Luxe', 'Bijoux', 'Sneakers',
      'Photographie', 'Shopping', 'Casanier', 'Aventurier',
    ],
  ),
  InterestCategory(
    label: 'Cinéma, séries & anime',
    emoji: '🎬',
    color: Color(0xFF3B82F6),
    shape: InterestShape.leaf,
    options: [
      'Netflix', 'K-dramas', 'Anime', 'Manga',
      'One Piece', 'Naruto', 'Harry Potter', 'Marvel',
      'DC Comics', 'Disney', 'Films d’horreur', 'Films romantiques',
      'Science-fiction', 'Comédies', 'Drames', 'Fantasy',
      'Thrillers', 'Documentaires',
    ],
  ),
  InterestCategory(
    label: 'Gaming',
    emoji: '🎮',
    color: Color(0xFFD946EF),
    shape: InterestShape.rectangle,
    options: [
      'PlayStation', 'Xbox', 'Nintendo', 'PC Gaming',
      'Call of Duty', 'Valorant', 'Fortnite', 'FIFA / EA FC',
      'Minecraft', 'GTA', 'League of Legends', 'Roblox',
      'Genshin Impact', 'Pokémon', 'Mortal Kombat', 'Jeux de course',
    ],
  ),
  InterestCategory(
    label: 'Voyage & découverte',
    emoji: '✈️',
    color: Color(0xFFEC4899),
    shape: InterestShape.stadium,
    options: [
      'Japon', 'Corée du Sud', 'Brésil', 'France',
      'USA', 'Italie', 'Espagne', 'Royaume-Uni',
      'Thaïlande', 'Mexique', 'Îles tropicales', 'Plage',
      'Voyage solo', 'Backpacking', 'City trips', 'Cultures étrangères',
    ],
  ),
  InterestCategory(
    label: 'Gastronomie & sorties',
    emoji: '🍜',
    color: Color(0xFFEAB308),
    shape: InterestShape.beveled,
    options: [
      'Sushi', 'Pizza', 'Burgers', 'Ramen',
      'Pâtisserie', 'Amateur de café', 'Bubble Tea', 'Tacos',
      'Cuisine italienne', 'Cuisine japonaise', 'Cocktails', 'Restaurants',
      'Cuisine saine', 'Chocolat',
    ],
  ),
  InterestCategory(
    label: 'Créativité & passions',
    emoji: '🎨',
    color: Color(0xFF0EA5E9),
    shape: InterestShape.rectangle,
    options: [
      'Dessin', 'Photographie', 'Vidéo', 'Écriture',
      'Piano', 'Guitare', 'Chant', 'Danse',
      'DJ', 'Théâtre', 'Mode & couture', 'Jardinage',
      'Chiens', 'Chats', 'Lecture', 'Psychologie',
    ],
  ),
  InterestCategory(
    label: 'Business & technologie',
    emoji: '💼',
    color: Color(0xFF14B8A6),
    shape: InterestShape.beveled,
    options: [
      'Entrepreneuriat', 'Finance', 'Investissement', 'Intelligence artificielle',
      'Programmation', 'Startups', 'Tech', 'Marketing',
      'E-commerce', 'Crypto', 'Développement personnel', 'Philosophie',
    ],
  ),
];

/// Every category — kept as its own name (rather than inlining
/// [kInterestCategories] at every call site) so helpers below read the same
/// regardless of how many taxonomies existed historically.
const List<InterestCategory> kAllInterestCategories = kInterestCategories;

/// The category set to show a user picking their interests. Every user sees
/// the same universal taxonomy now — [country] is accepted (and ignored) so
/// existing call sites don't need to change.
List<InterestCategory> interestCategoriesFor(String country) {
  return kInterestCategories;
}

/// Cyclic Relief-3D palette for interest tags (display order on the profile).
/// Colour is assigned by index in the list: `PALETTE[i % length]`.
const List<Color> kInterestTagPalette = [
  Color(0xFF22C55E), // vert
  Color(0xFFF97316), // orange
  Color(0xFFD946EF), // magenta
  Color(0xFF3B82F6), // bleu
  Color(0xFFEAB308), // jaune
  Color(0xFFEC4899), // rose
  Color(0xFF8B5CF6), // violet
  Color(0xFF0EA5E9), // cyan
  Color(0xFFEF4444), // rouge
  Color(0xFF14B8A6), // teal
];

/// Palette colour for the tag at [index] in a displayed interests list.
Color interestPaletteColor(int index) =>
    kInterestTagPalette[index % kInterestTagPalette.length];

/// Darken [color] by multiplying each RGB channel by `(1 - amount)`.
/// Used for the hard bottom lip of the Relief-3D tag shadow (amount 0.38).
Color interestDarken(Color color, [double amount = 0.38]) {
  return Color.from(
    alpha: color.a,
    red: color.r * (1 - amount),
    green: color.g * (1 - amount),
    blue: color.b * (1 - amount),
  );
}

/// Colour for a chip [label] = its CATEGORY colour. Falls back to a neutral
/// slate for a tag no longer in the taxonomy (e.g. one picked under the old
/// France/Japan taxonomy) so old selections keep rendering, just undyed.
///
/// Prefer [interestPaletteColor] for profile / discover display chips (Relief
/// 3D handoff). This helper remains for category-tinted picker headers.
Color interestColor(String label) {
  for (final c in kAllInterestCategories) {
    if (c.options.contains(label)) return c.color;
  }
  return const Color(0xFF64748B);
}

/// Each interest's own emoji — the category's alone put ⚽ on "Tennis".
/// Keyed by the stored label; an option missing here falls back to its
/// category emoji.
const Map<String, String> _kInterestEmoji = {
  // Sport
  'Football': '⚽', 'Basketball': '🏀', 'Tennis': '🎾', 'MMA': '🥋',
  'Formule 1': '🏎️', 'Course à pied': '🏃', 'Musculation': '🏋️',
  'Yoga': '🧘',
  // Musique
  'Rap': '🎧', 'R&B': '🎧', 'K-pop': '🎧', 'J-pop': '🇯🇵', 'Rock': '🎧',
  'Afrobeats': '🎧', 'Karaoké': '🎤', 'Vocaloid': '🎹',
  // Gaming
  'Nintendo': '🎮', 'Pokémon': '👾', 'Arcades': '🕹️', 'Compétitif': '🏆',
  'Casual': '🎲', 'PlayStation': '🎮', 'PC': '🖥️', 'Mobile': '📱',
  // Divertissement
  'Manga': '📖', 'Anime': '🍥', 'Studio Ghibli': '🍃',
  'One Piece': '🏴‍☠️', 'Naruto': '🍥', 'Dragon Ball': '🐉',
  'Demon Slayer': '🗡️', 'Cosplay': '🦸', 'Cinéma': '🎬', 'Séries': '🍿',
  // Cuisine
  'Sushi': '🍣', 'Ramen': '🍜', 'Matcha': '🍵', 'Wagyū': '🥩',
  'Tempura': '🍤', 'Croissant': '🥐', 'Fromage': '🧀', 'Pâtisserie': '🍰',
  'Vin': '🍷', 'Café': '☕',
  // Voyage
  'Tour Eiffel': '🗼', 'Paris': '🇫🇷', 'Versailles': '👑', 'Notre-Dame': '⛪',
  'Arc de Triomphe': '🏛️', 'Châteaux': '🏰', 'Mont Fuji': '🗻',
  'Tokyo': '🏙️', 'Kyoto': '⛩️', 'Osaka': '🏯',
  // Nature & Bien-être
  'Onsen': '♨️', 'Jardins zen': '🎋', 'Bonsaï': '🌳', 'Calligraphie': '🖌️',
  'Bambou': '🎍', 'Randonnée': '🥾', 'Nature': '🌿',
  // Art & Culture
  'Samouraïs': '⚔️', 'Sakura': '🌸', 'Kimono': '👘', 'Temples': '🛕',
  'Louvre': '🔺', 'Monet': '🎨', 'Littérature': '📖', 'Musées': '🖼️',
  'Théâtre': '🎭', 'Architecture': '🏢',
  // Lifestyle
  'Mode': '👗', 'Haute couture': '🧵', 'Parfum': '💐', 'Luxe': '👠',
  'Bijoux': '💎', 'Kawaii': '🎀', 'Romance': '💕', 'Terrasses': '🥂',
  'Marchés': '🧺', 'Flâner': '🚶',
  // Ambition
  'Entrepreneuriat': '💼', 'Startups': '🚀', 'Tech': '📱', 'Robots': '🤖',
  'Finance': '💰', 'Investissement': '📈', 'Études': '🎓', 'Carrière': '💼',
  // Pins des 10 familles (décembre 2026). Les anciennes entrées ci-dessus
  // restent : des profils les portent encore.
  'Ariana Grande': '🎤',
  'Taylor Swift': '🎤',
  'Billie Eilish': '🎤',
  'Beyoncé': '🎤',
  'Rihanna': '🎤',
  'The Weeknd': '🎤',
  'Drake': '🎤',
  'Travis Scott': '🎤',
  'Bad Bunny': '🎤',
  'Bruno Mars': '🎤',
  'Justin Bieber': '🎤',
  'Dua Lipa': '🎤',
  'SZA': '🎤',
  'Lana Del Rey': '🎤',
  'Doja Cat': '🎤',
  'Sabrina Carpenter': '🎤',
  'Olivia Rodrigo': '🎤',
  'Lady Gaga': '🎤',
  'Michael Jackson': '🎤',
  'Adele': '🎤',
  'Amapiano': '🎧',
  'Reggaeton': '🎧',
  'Hip-hop': '🎧',
  'Jazz': '🎧',
  'EDM': '🎧',
  'House': '🎧',
  'Gospel': '🎧',
  'Soul': '🎧',
  'Musique latine': '🎧',
  'Kim Kardashian': '🌟',
  'Kylie Jenner': '🌟',
  'Kendall Jenner': '🌟',
  'Zendaya': '🌟',
  'Bella Hadid': '🌟',
  'Hailey Bieber': '🌟',
  'Cristiano Ronaldo': '🌟',
  'Lionel Messi': '🌟',
  'Kylian Mbappé': '🌟',
  'LeBron James': '🌟',
  'MrBeast': '🌟',
  'IShowSpeed': '🌟',
  'Kai Cenat': '🌟',
  'Squeezie': '🌟',
  'Central Cee': '🌟',
  'Disney': '🌟',
  'Marvel': '🌟',
  'Netflix': '🌟',
  'Reality TV': '🌟',
  'Boxe': '🥊',
  'Natation': '🏊',
  'Cyclisme': '🚴',
  'Volleyball': '🏐',
  'NFL': '🏈',
  'Rugby': '🏉',
  'Tennis de table': '🏓',
  'Escalade': '🧗',
  'Skateboard': '🛹',
  'Surf': '🏄',
  'Ski': '⛷️',
  'UFC': '🥊',
  'Badminton': '🏸',
  'Romantique': '❤️',
  'Câlin': '🥰',
  'Chill': '😎',
  'Fêtard': '🎉',
  'Noctambule': '🌙',
  'Matinal': '☀️',
  'Méditation': '🧘',
  'Self-care': '💅',
  'Glow up': '✨',
  'Makeup': '💄',
  'Skincare': '🧴',
  'Fashion': '👗',
  'Sneakers': '👟',
  'Photographie': '📸',
  'Shopping': '🛍️',
  'Casanier': '🏡',
  'Aventurier': '🌍',
  'K-dramas': '🎬',
  'Harry Potter': '⚡',
  'DC Comics': '🦇',
  'Films d’horreur': '🧟',
  'Films romantiques': '💕',
  'Science-fiction': '🚀',
  'Comédies': '😂',
  'Drames': '🎭',
  'Fantasy': '🧙',
  'Thrillers': '🧩',
  'Documentaires': '🎥',
  'Xbox': '🎮',
  'PC Gaming': '💻',
  'Call of Duty': '🔫',
  'Valorant': '🎯',
  'Fortnite': '🏆',
  'FIFA / EA FC': '⚽',
  'Minecraft': '🧱',
  'GTA': '🚗',
  'League of Legends': '🏹',
  'Roblox': '🎮',
  'Genshin Impact': '🎮',
  'Mortal Kombat': '🥷',
  'Jeux de course': '🏎️',
  'Japon': '🇯🇵',
  'Corée du Sud': '🇰🇷',
  'Brésil': '🇧🇷',
  'France': '🇫🇷',
  'USA': '🇺🇸',
  'Italie': '🇮🇹',
  'Espagne': '🇪🇸',
  'Royaume-Uni': '🇬🇧',
  'Thaïlande': '🇹🇭',
  'Mexique': '🇲🇽',
  'Îles tropicales': '🏝️',
  'Plage': '🏖️',
  'Voyage solo': '✈️',
  'Backpacking': '🎒',
  'City trips': '🏙️',
  'Cultures étrangères': '🌍',
  'Pizza': '🍕',
  'Burgers': '🍔',
  'Amateur de café': '☕',
  'Bubble Tea': '🧋',
  'Tacos': '🌮',
  'Cuisine italienne': '🍝',
  'Cuisine japonaise': '🍱',
  'Cocktails': '🍹',
  'Restaurants': '🍽️',
  'Cuisine saine': '🥗',
  'Chocolat': '🍫',
  'Dessin': '🎨',
  'Vidéo': '🎥',
  'Écriture': '✍️',
  'Piano': '🎹',
  'Guitare': '🎸',
  'Chant': '🎤',
  'Danse': '💃',
  'DJ': '🎧',
  'Mode & couture': '🧵',
  'Jardinage': '🪴',
  'Chiens': '🐶',
  'Chats': '🐱',
  'Lecture': '📚',
  'Psychologie': '🧠',
  'Intelligence artificielle': '🤖',
  'Programmation': '💻',
  'Marketing': '📊',
  'E-commerce': '🛒',
  'Crypto': '₿',
  'Développement personnel': '🎯',
  'Philosophie': '📚',
};

/// Emoji for a chip [label]: the interest's own ([_kInterestEmoji]), else its
/// category's, or '' for a tag no longer in the taxonomy. Used by the
/// Discover card pills and every read-only interest display.
String interestEmoji(String label) {
  final own = _kInterestEmoji[label];
  if (own != null) return own;
  for (final c in kAllInterestCategories) {
    if (c.options.contains(label)) return c.emoji;
  }
  return '';
}

/// Shape for a chip [label] = its CATEGORY shape. Mirrors [interestColor];
/// falls back to a pill for a tag no longer in the taxonomy. Picker rows know
/// their own category, so they pass `cat.shape` directly instead (this is for
/// the read-only profile display, where only the stored label is known).
InterestShape interestShape(String label) {
  for (final c in kAllInterestCategories) {
    if (c.options.contains(label)) return c.shape;
  }
  return InterestShape.stadium;
}

/// Builds the [OutlinedBorder] for an [InterestShape], optionally with a
/// [side] (the chip's outline). Used by the chip widgets so the Material
/// fill, the ink ripple and the border all share one silhouette.
OutlinedBorder interestShapeBorder(
  InterestShape shape, {
  BorderSide side = BorderSide.none,
}) {
  switch (shape) {
    case InterestShape.stadium:
      return StadiumBorder(side: side);
    case InterestShape.rounded:
      return RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: side,
      );
    case InterestShape.rectangle:
      return RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: side,
      );
    case InterestShape.leaf:
      return RoundedRectangleBorder(
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          bottomRight: Radius.circular(18),
          topRight: Radius.circular(5),
          bottomLeft: Radius.circular(5),
        ),
        side: side,
      );
    case InterestShape.beveled:
      return BeveledRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: side,
      );
  }
}
