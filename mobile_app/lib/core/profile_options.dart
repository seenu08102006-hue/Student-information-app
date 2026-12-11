/// Choices offered by the profile setup. Students can also type their own
/// department and skills; degree and year are picked from these.
library;

const degreeOptions = [
  'B.Tech / B.E.',
  'B.Sc',
  'BCA',
  'B.Com',
  'BBA',
  'BA',
  'B.Pharm',
  'MBBS',
  'B.Arch',
  'LLB',
  'Diploma',
  'M.Tech / M.E.',
  'M.Sc',
  'MCA',
  'MBA',
  'MA',
  'PhD',
  'Other',
];

const academicYearOptions = [
  '1st year',
  '2nd year',
  '3rd year',
  '4th year',
  '5th year',
  'Postgraduate',
  'Graduated',
];

const departmentSuggestions = [
  'Computer Science',
  'Information Technology',
  'AI & Data Science',
  'Electronics & Communication',
  'Electrical',
  'Mechanical',
  'Civil',
  'Chemical',
  'Biotechnology',
  'Physics',
  'Mathematics',
  'Commerce',
  'Management',
  'Design',
];

const skillSuggestions = [
  'Python',
  'Java',
  'C++',
  'JavaScript',
  'React',
  'Flutter',
  'SQL',
  'Machine Learning',
  'Data Analysis',
  'UI/UX Design',
  'Cloud',
  'Cybersecurity',
  'Embedded Systems',
  'CAD',
  'Public Speaking',
  'Writing',
];

/// The server keeps at most this many skills (sp_clean_skills).
const maxSkills = 20;

/// And at most this many characters of each.
const maxSkillLength = 40;
