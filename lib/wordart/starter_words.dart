// Starter words for word art — port of the web's lib/wordart/starter-words.ts
// (English only; the app has no Serbian). An empty word list used to draw the whole
// portrait out of the placeholder "WORD", and about a third of word-art users never
// typed anything, so that is what they saw. Now an empty list shows the FIRST theme
// as example words, and the panel offers these themes as one-tap starting points.

class StarterTheme {
  const StarterTheme(this.id, this.emoji, this.label, this.words);

  final String id;
  final String emoji;
  final String label;
  final List<String> words;
}

const List<StarterTheme> starterThemes = [
  StarterTheme('love', '❤️', 'Love', [
    'love',
    'forever',
    'my person',
    'always',
    'you & me',
    'together',
    'soulmate',
    'home',
  ]),
  StarterTheme('family', '👨‍👩‍👧', 'Family', [
    'family',
    'home',
    'love',
    'together',
    'mom',
    'dad',
    'memories',
    'forever',
  ]),
  StarterTheme('birthday', '🎂', 'Birthday', [
    'happy birthday',
    'cheers',
    'make a wish',
    'celebrate',
    'love you',
    'best day',
    'party',
    'another year',
  ]),
  StarterTheme('pet', '🐾', 'Pet', [
    'best friend',
    'buddy',
    'cuddles',
    'loyal',
    'playtime',
    'love',
    'home',
    'forever',
  ]),
  StarterTheme('travel', '✈️', 'Travel', [
    'adventure',
    'wanderlust',
    'explore',
    'sunsets',
    'road trip',
    'memories',
    'together',
    'see the world',
  ]),
];

/// What the picture shows while the list has no usable words (newline-joined, the
/// form the word list is stored in).
String get exampleWordsText => starterThemes.first.words.join('\n');

/// Word art looks its best from about this many phrases; fewer reads repetitive.
const int wordsTarget = 8;
